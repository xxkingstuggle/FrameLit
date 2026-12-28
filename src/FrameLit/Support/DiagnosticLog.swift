// DiagnosticLog.swift
// FrameLit

import ApplicationServices
import Foundation
import Darwin

/// Local, bounded, privacy-conscious diagnostic log (`~/Library/Logs/FrameLit`).
///
/// Design constraints (see README "Diagnostic log"):
/// - Callers only enqueue; formatting, file I/O and rotation run on one serial
///   utility queue, never on the main thread or in an event-tap callback.
/// - The queue is bounded (`queueCapacity`); when full, lines are dropped and
///   counted, never blocked on. Hot paths use `rateKey`/`minInterval`.
/// - Disk errors never throw or crash: the log marks itself unavailable, drops
///   (and counts) lines, and retries after `retryInterval`.
/// - It does NOT install signal handlers or try to capture a stack in a fatal
///   signal context. macOS writes the crash report; on the next launch this
///   log only notes that the previous session had no clean-exit marker.
/// - Free-form text is not accepted: callers pass an event token plus short
///   key/value fields, which are sanitized (control characters, paths, and
///   sensitive-looking keys are removed) before being written.
enum LogSeverity: Int, Comparable {
    case debug, info, warning, error

    static func < (a: LogSeverity, b: LogSeverity) -> Bool { a.rawValue < b.rawValue }

    var label: String {
        switch self {
        case .debug: return "DEBUG"
        case .info: return "INFO"
        case .warning: return "WARN"
        case .error: return "ERROR"
        }
    }
}

enum LogCategory: String {
    case lifecycle, accessibility, tap, command, settings, menu, preferences, diagnostics
}

final class DiagnosticLog {

    struct Configuration {
        var directory: URL
        var baseName = "FrameLit"
        /// Size at which the active file rotates.
        var maxFileBytes = 2 * 1024 * 1024
        /// Active file plus rotated files (`FrameLit.log`, `FrameLit.1.log` …).
        var maxFiles = 5
        /// Maximum entries waiting for the writer; beyond this lines are dropped.
        var queueCapacity = 2048
        var minimumSeverity: LogSeverity = .info
        /// How long to wait before retrying after an I/O failure.
        var retryInterval: TimeInterval = 30
        /// How often an open file is checked for having been deleted or replaced.
        var pathCheckInterval: TimeInterval = 5
        var version = "unknown"
        var build = "unknown"
        var reportsDirectory: URL?
        var processIsAlive: (Int32) -> Bool = { pid in kill(pid, 0) == 0 || errno == EPERM }

        static func standard() -> Configuration {
            let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library")
            var configuration = Configuration(
                directory: library.appendingPathComponent("Logs/FrameLit", isDirectory: true))
            let info = Bundle.main.infoDictionary
            configuration.version = info?["CFBundleShortVersionString"] as? String ?? "unknown"
            configuration.build = info?["CFBundleVersion"] as? String ?? "unknown"
            configuration.reportsDirectory = library.appendingPathComponent("Logs/DiagnosticReports", isDirectory: true)
            return configuration
        }
    }

    struct Stats {
        var linesWritten = 0
        var droppedQueueFull = 0
        var droppedUnavailable = 0
        var rotations = 0
        var writeErrors = 0
        var isAvailable = false
    }

    /// Process-wide log. Inactive (every call is a no-op, nothing touches disk)
    /// until `startSession()`, so unit-test binaries that link the app sources
    /// never write to the user's real log directory.
    static let shared = DiagnosticLog(configuration: .standard())

    /// Display form of the system crash-report folder; with the current time-zone
    /// identifier (`Asia/Shanghai`), the only slash-containing values the
    /// sanitizer lets through.
    static let reportsDirectoryDisplay = "~/Library/Logs/DiagnosticReports"

    static let maxFieldBytes = 200

    let sessionID: String
    let processID = getpid()
    private let configuration: Configuration
    private let lineLimit: Int
    private let launchUptime = ProcessInfo.processInfo.systemUptime
    private let launchDate = Date()

    private let queue = DispatchQueue(label: "com.xxkingstuggle.FrameLit.diagnostics", qos: .utility)

    // Guarded by `lock`.
    private let lock = NSLock()
    private var isActive = false
    private var pending = 0
    private var droppedQueueFull = 0
    private var lastTrust: Bool?
    private var limiter: [String: (last: TimeInterval, suppressed: Int)] = [:]

    // Confined to `queue`.
    private var fd: Int32 = -1
    private var openInode: ino_t = 0
    private var currentSize = 0
    private var lastPathCheck: TimeInterval = 0
    private var unavailableUntil: TimeInterval = 0
    private var droppedUnavailable = 0
    private var stats = Stats()
    private let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX"
        return formatter
    }()

    init(configuration: Configuration, sessionID: String? = nil) {
        var configuration = configuration
        configuration.maxFiles = max(1, configuration.maxFiles)
        configuration.queueCapacity = max(1, configuration.queueCapacity)
        self.configuration = configuration
        self.sessionID = sessionID ?? String(UUID().uuidString.prefix(8)).lowercased()
        self.lineLimit = max(160, min(2048, configuration.maxFileBytes / 4))
    }

    var directoryURL: URL { configuration.directory }
    var activeFileURL: URL { fileURL(index: 0) }

    private func fileURL(index: Int) -> URL {
        let name = index == 0 ? "\(configuration.baseName).log" : "\(configuration.baseName).\(index).log"
        return configuration.directory.appendingPathComponent(name)
    }

    private var markerURL: URL {
        configuration.directory.appendingPathComponent("\(configuration.baseName)-session.json")
    }

    // MARK: Public API

    /// Enqueue one line. Never blocks, never throws.
    /// - Parameters:
    ///   - event: short token such as `tap-created`.
    ///   - fields: short facts (enum raw values, counts, ids). Never titles,
    ///     paths, coordinates, typed text or credentials.
    ///   - rateKey/minInterval: collapse a repeating event to one line per
    ///     interval; the next line carries `suppressed=N`.
    func log(_ severity: LogSeverity, _ category: LogCategory, _ event: String,
             _ fields: [String: String] = [:],
             rateKey: String? = nil, minInterval: TimeInterval = 0) {
        guard severity >= configuration.minimumSeverity else { return }
        let now = ProcessInfo.processInfo.systemUptime
        var suppressed = 0

        lock.lock()
        guard isActive else { lock.unlock(); return }
        if let rateKey, minInterval > 0 {
            if let state = limiter[rateKey], now - state.last < minInterval {
                limiter[rateKey]?.suppressed += 1
                lock.unlock()
                return
            }
            suppressed = limiter[rateKey]?.suppressed ?? 0
            if limiter.count > 256 { limiter.removeAll() }
            limiter[rateKey] = (now, 0)
        }
        guard pending < configuration.queueCapacity else {
            droppedQueueFull += 1
            lock.unlock()
            return
        }
        pending += 1
        lock.unlock()

        let date = Date()
        let uptime = now - launchUptime
        queue.async { [self] in
            var allFields = fields
            if suppressed > 0 { allFields["suppressed"] = String(suppressed) }
            writeEntry(date: date, uptime: uptime, severity: severity, category: category,
                       event: event, fields: allFields, counted: true)
            lock.lock(); pending -= 1; lock.unlock()
        }
    }

    /// Record Accessibility trust only when it differs from the last observation.
    /// Cheap enough for pointer paths: one lock and a comparison.
    func noteAccessibilityTrust(_ trusted: Bool) {
        lock.lock()
        let previous = lastTrust
        if isActive { lastTrust = trusted }
        lock.unlock()
        guard previous != trusted else { return }
        let state = trusted ? "trusted" : "untrusted"
        log(trusted || previous == nil ? .info : .warning, .accessibility,
            previous == nil ? "trust-initial" : "trust-changed",
            ["state": state, "previous": previous.map { $0 ? "trusted" : "untrusted" } ?? "unknown"])
    }

    /// A tap macOS disabled (timeout or user input) and we re-enabled. Rate
    /// limited: a flapping tap produces one line per 5 s with `suppressed=N`.
    func noteTapDisabled(tap: String, byTimeout: Bool, reenabled: Bool?) {
        noteAccessibilityTrust(AXIsProcessTrusted())   // revoked trust is a common cause
        log(.warning, .tap, "tap-disabled-reenable",
            ["tap": tap, "reason": byTimeout ? "timeout" : "user-input",
             "enabledAfter": reenabled.map(String.init) ?? "no-tap"],
            rateKey: "tap-disabled-\(tap)", minInterval: 5)
    }

    /// Wait (bounded) until everything enqueued so far is written and synced.
    @discardableResult
    func flush(timeout: TimeInterval = 2) -> Bool {
        let done = DispatchSemaphore(value: 0)
        queue.async { [self] in
            if fd >= 0 { _ = fsync(fd) }
            done.signal()
        }
        return done.wait(timeout: .now() + timeout) == .success
    }

    /// Counters for tests and support. Only call after `flush()`.
    func snapshot() -> Stats {
        let queueFull: Int = { lock.lock(); defer { lock.unlock() }; return droppedQueueFull }()
        return queue.sync {
            var copy = stats
            copy.droppedQueueFull = queueFull
            copy.droppedUnavailable = droppedUnavailable
            copy.isAvailable = fd >= 0
            return copy
        }
    }

    static func describe(_ error: Error) -> String {
        let nsError = error as NSError
        return "\(nsError.domain)#\(nsError.code)"
    }

    // MARK: Sessions

    private struct SessionMarker: Codable {
        var sessionID: String
        var pid: Int32
        var version: String
        var build: String
        var startedEpoch: Double
        var started: String
        var state: String   // "running" | "ended"
    }

    /// Activate logging, report how the previous session ended, and write the
    /// start marker. All disk work happens on the writer queue.
    func startSession() {
        lock.lock()
        let already = isActive
        isActive = true
        lock.unlock()
        guard !already else { return }
        let started = Date()
        queue.async { [self] in
            beginSession(started: started)
        }
    }

    /// Normal termination: write the end marker and flush (bounded wait).
    func endSession(reason: String = "terminate") {
        lock.lock(); let active = isActive; lock.unlock()
        guard active else { return }
        log(.info, .lifecycle, "session-end", ["reason": reason, "clean": "true"])
        queue.async { [self] in
            writeMarker(state: "ended")
        }
        flush(timeout: 2)
    }

    private func beginSession(started: Date) {
        _ = ensureOpen()
        let previous = readMarker()
        var fields: [String: String] = [:]
        var severity = LogSeverity.info
        var unclean = false
        if let previous, previous.state == "running" {
            let other = previous.pid != processID && configuration.processIsAlive(previous.pid)
            if other {
                fields["state"] = "other-instance-running"
            } else {
                fields["state"] = "unclean"
                fields["note"] = "no-clean-exit-marker;cause-unknown"
                severity = .warning
                unclean = true
            }
        } else {
            fields["state"] = previous == nil ? "none" : "clean"
        }
        if let previous {
            fields["prevSession"] = previous.sessionID
            fields["prevPid"] = String(previous.pid)
            fields["prevVersion"] = previous.version
            fields["prevBuild"] = previous.build
            fields["prevStarted"] = previous.started
        }
        writeEntry(date: Date(), uptime: ProcessInfo.processInfo.systemUptime - launchUptime,
                   severity: severity, category: .lifecycle, event: "previous-session",
                   fields: fields, counted: false)
        if unclean, let previous {
            noteSystemReports(since: Date(timeIntervalSince1970: previous.startedEpoch))
        }
        writeMarker(state: "running", started: started)
        writeEntry(date: Date(), uptime: ProcessInfo.processInfo.systemUptime - launchUptime,
                   severity: .info, category: .lifecycle, event: "session-start",
                   fields: ["version": configuration.version, "build": configuration.build,
                            "os": ProcessInfo.processInfo.operatingSystemVersionString,
                            "timezone": TimeZone.current.identifier],
                   counted: false)
    }

    /// Names (never contents) of macOS crash reports that appeared since the
    /// previous session started, so a person can find them.
    private func noteSystemReports(since: Date) {
        guard let directory = configuration.reportsDirectory,
              let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
        let prefix = "\(configuration.baseName)-"
        let reports: [(String, Date)] = names.compactMap { name in
            guard name.hasPrefix(prefix), name.hasSuffix(".ips") || name.hasSuffix(".crash"),
                  let date = (try? FileManager.default.attributesOfItem(
                    atPath: directory.appendingPathComponent(name).path))?[.modificationDate] as? Date,
                  date >= since else { return nil }
            return (name, date)
        }.sorted { $0.1 > $1.1 }
        var fields = ["count": String(reports.count), "dir": Self.reportsDirectoryDisplay]
        for (index, report) in reports.prefix(3).enumerated() { fields["report\(index + 1)"] = report.0 }
        writeEntry(date: Date(), uptime: ProcessInfo.processInfo.systemUptime - launchUptime,
                   severity: .warning, category: .lifecycle, event: "system-reports-since-previous-start",
                   fields: fields, counted: false)
    }

    private func readMarker() -> SessionMarker? {
        guard let data = try? Data(contentsOf: markerURL) else { return nil }
        return try? JSONDecoder().decode(SessionMarker.self, from: data)
    }

    private func writeMarker(state: String, started: Date? = nil) {
        let startDate = started ?? launchDate
        let marker = SessionMarker(sessionID: sessionID, pid: processID,
                                   version: configuration.version, build: configuration.build,
                                   startedEpoch: startDate.timeIntervalSince1970,
                                   started: formatter.string(from: startDate), state: state)
        guard let data = try? JSONEncoder().encode(marker) else { return }
        do {
            try FileManager.default.createDirectory(at: configuration.directory,
                                                    withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try data.write(to: markerURL, options: .atomic)
        } catch {
            stats.writeErrors += 1
        }
    }

    // MARK: Formatting

    static func sanitize(_ text: String, maxBytes: Int) -> String {
        var result = String.UnicodeScalarView()
        var bytes = 0
        for scalar in text.unicodeScalars {
            let cleaned: Unicode.Scalar = (scalar.value < 0x20 || scalar.value == 0x7f
                                           || scalar.properties.generalCategory == .control
                                           || scalar.properties.generalCategory == .lineSeparator
                                           || scalar.properties.generalCategory == .paragraphSeparator)
                ? " " : scalar
            let size = String(cleaned).utf8.count
            if bytes + size > maxBytes { break }   // never split a multibyte scalar
            result.append(cleaned)
            bytes += size
        }
        return String(result)
    }

    private static let sensitiveKeyParts = ["title", "path", "url", "token", "secret", "password", "text",
                                            "key", "name", "coord", "point", "frame", "position", "origin",
                                            "rect", "user", "pref", "value", "content", "input"]

    static func field(key rawKey: String, value rawValue: String) -> String {
        let key = String(sanitize(rawKey, maxBytes: 40).unicodeScalars.filter {
            CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == "-"
        })
        let lowered = key.lowercased()
        var value = sanitize(rawValue, maxBytes: maxFieldBytes)
        if key.isEmpty { return "" }
        if sensitiveKeyParts.contains(where: { lowered.contains($0) }) {
            value = "<redacted>"
        } else if value.contains("/") && value != reportsDirectoryDisplay
                    && value != TimeZone.current.identifier {
            value = "<redacted-path>"
        }
        if value.isEmpty || value.contains(" ") || value.contains("=") || value.contains("\"") {
            value = "\"" + value.replacingOccurrences(of: "\"", with: "'") + "\""
        }
        return "\(key)=\(value)"
    }

    private func format(date: Date, uptime: TimeInterval, severity: LogSeverity, category: LogCategory,
                        event: String, fields: [String: String]) -> Data {
        var line = formatter.string(from: date)
        line += String(format: " up=%.3fs pid=%d sid=%@ ", max(0, uptime), processID, sessionID)
        line += "\(severity.label) \(category.rawValue) \(Self.sanitize(event, maxBytes: 64).replacingOccurrences(of: " ", with: "_"))"
        for key in fields.keys.sorted() {
            let rendered = Self.field(key: key, value: fields[key] ?? "")
            if !rendered.isEmpty { line += " " + rendered }
        }
        var data = Data(Self.sanitize(line, maxBytes: lineLimit - 1).utf8)
        data.append(0x0A)
        return data
    }

    // MARK: Writer (queue-confined)

    private func writeEntry(date: Date, uptime: TimeInterval, severity: LogSeverity, category: LogCategory,
                            event: String, fields: [String: String], counted: Bool) {
        let dropped: Int = { lock.lock(); defer { lock.unlock() }; let d = droppedQueueFull; return d }()
        if dropped > stats.droppedQueueFull {
            let delta = dropped - stats.droppedQueueFull
            stats.droppedQueueFull = dropped
            _ = append(format(date: date, uptime: uptime, severity: .warning, category: .diagnostics,
                              event: "log-lines-dropped", fields: ["reason": "queue-full", "count": String(delta)]))
        }
        let data = format(date: date, uptime: uptime, severity: severity, category: category,
                          event: event, fields: fields)
        if append(data), counted { stats.linesWritten += 1 }
    }

    /// Returns true when the bytes reached the file.
    private func append(_ data: Data) -> Bool {
        guard ensureOpen() else { droppedUnavailable += 1; return false }
        if currentSize > 0, currentSize + data.count > configuration.maxFileBytes {
            rotate()
            guard ensureOpen() else { droppedUnavailable += 1; return false }
        }
        return rawWrite(data)
    }

    private func rawWrite(_ data: Data) -> Bool {
        let ok: Bool = data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let written = write(fd, buffer.baseAddress! + offset, buffer.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                offset += written
            }
            return true
        }
        if ok {
            currentSize += data.count
        } else {
            stats.writeErrors += 1
            droppedUnavailable += 1
            markUnavailable()
        }
        return ok
    }

    private func markUnavailable() {
        if fd >= 0 { close(fd); fd = -1 }
        unavailableUntil = ProcessInfo.processInfo.systemUptime + configuration.retryInterval
    }

    private func ensureOpen() -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        if fd >= 0 {
            // Notice the file or folder being deleted/replaced while we hold it open.
            guard now - lastPathCheck >= configuration.pathCheckInterval else { return true }
            lastPathCheck = now
            var info = stat()
            if stat(activeFileURL.path, &info) == 0, info.st_ino == openInode { return true }
            close(fd); fd = -1
        }
        guard now >= unavailableUntil else { return false }
        do {
            try FileManager.default.createDirectory(at: configuration.directory,
                                                    withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch {
            stats.writeErrors += 1
            markUnavailable()
            return false
        }
        let opened = open(activeFileURL.path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o600)
        var info = stat()
        guard opened >= 0, fstat(opened, &info) == 0 else {
            if opened >= 0 { close(opened) }
            stats.writeErrors += 1
            markUnavailable()
            return false
        }
        fd = opened
        openInode = info.st_ino
        currentSize = Int(info.st_size)
        lastPathCheck = now
        if currentSize >= configuration.maxFileBytes { rotate(); return ensureOpen() }
        if currentSize == 0 { writeHeader() }
        return fd >= 0
    }

    /// First line of every file, so a rotated file still says who wrote it.
    private func writeHeader() {
        var fields = ["version": configuration.version, "build": configuration.build,
                      "timezone": TimeZone.current.identifier, "maxFileBytes": String(configuration.maxFileBytes),
                      "maxFiles": String(configuration.maxFiles)]
        if droppedUnavailable > 0 {
            fields["droppedWhileUnavailable"] = String(droppedUnavailable)
            stats.droppedUnavailable += droppedUnavailable
            droppedUnavailable = 0
        }
        _ = rawWrite(format(date: Date(), uptime: ProcessInfo.processInfo.systemUptime - launchUptime,
                            severity: .info, category: .diagnostics, event: "log-file-opened", fields: fields))
    }

    private func rotate() {
        if fd >= 0 { _ = fsync(fd); close(fd); fd = -1 }
        let manager = FileManager.default
        let last = configuration.maxFiles - 1
        if last >= 1 {
            try? manager.removeItem(at: fileURL(index: last))
            if last >= 2 {
                for index in stride(from: last - 1, through: 1, by: -1) {
                    try? manager.moveItem(at: fileURL(index: index), to: fileURL(index: index + 1))
                }
            }
            try? manager.moveItem(at: activeFileURL, to: fileURL(index: 1))
        }
        // maxFiles == 1, or the rename failed: the oversized file must not survive.
        if manager.fileExists(atPath: activeFileURL.path) {
            if (try? manager.removeItem(at: activeFileURL)) == nil {
                stats.writeErrors += 1
                markUnavailable()
                return
            }
        }
        stats.rotations += 1
    }
}
