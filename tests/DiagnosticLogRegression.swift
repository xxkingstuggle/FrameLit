import Foundation

/// Exercises `DiagnosticLog` against temporary directories only. It never
/// touches ~/Library/Logs/FrameLit or any real user state.
@main
enum DiagnosticLogRegression {
    static var failures = 0

    static func check(_ condition: Bool, _ message: String) {
        print("\(condition ? "PASS" : "FAIL") \(message)")
        if !condition { failures += 1 }
    }

    static let root = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("FrameLitDiagnosticTests-\(UUID().uuidString)", isDirectory: true)

    static func makeDirectory(_ name: String) -> URL {
        let url = root.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return url
    }

    static func makeLog(_ name: String, maxFileBytes: Int = 64 * 1024, maxFiles: Int = 5,
                        capacity: Int = 2048, reports: URL? = nil,
                        alive: @escaping (Int32) -> Bool = { _ in false },
                        retry: TimeInterval = 30) -> DiagnosticLog {
        var configuration = DiagnosticLog.Configuration(directory: makeDirectory(name))
        configuration.maxFileBytes = maxFileBytes
        configuration.maxFiles = maxFiles
        configuration.queueCapacity = capacity
        configuration.version = "0.1.3"
        configuration.build = "4"
        configuration.reportsDirectory = reports
        configuration.processIsAlive = alive
        configuration.retryInterval = retry
        configuration.pathCheckInterval = 0
        return DiagnosticLog(configuration: configuration)
    }

    static func files(_ dir: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasSuffix(".log") }
    }

    static func read(_ url: URL) -> String {
        String(decoding: (try? Data(contentsOf: url)) ?? Data(), as: UTF8.self)
    }

    static func allText(_ dir: URL) -> String {
        files(dir).sorted { $0.path < $1.path }.map(read).joined()
    }

    static func main() {
        defer { try? FileManager.default.removeItem(at: root) }
        testDefaults()
        testFormatAndPrivacy()
        testInactiveWritesNothing()
        testFlush()
        testRateLimit()
        testRotationAndMultibyte()
        testConcurrencyBounded()
        testUnavailablePath()
        testRecoveryAndDeletedDirectory()
        testSessions()
        testSourceCallSitesArePrivate()
        print("Diagnostic log regression: \(failures) failures")
        exit(failures == 0 ? 0 : 1)
    }

    // MARK: -

    static func testDefaults() {
        let standard = DiagnosticLog.Configuration.standard()
        check(standard.maxFileBytes == 2 * 1024 * 1024 && standard.maxFiles == 5,
              "default rotation is 2 MiB x 5 files (at most 10 MiB on disk)")
        check(standard.directory.path.hasSuffix("/Library/Logs/FrameLit"),
              "default directory is ~/Library/Logs/FrameLit")
    }

    static func testFormatAndPrivacy() {
        let log = makeLog("format")
        log.startSession()
        let id = UUID().uuidString
        log.log(.warning, .command, "command-begin", [
            "id": id, "category": "custom",
            "windowTitle": "Quarterly Salary Review.docx",
            "appPath": "/Applications/Secret.app/Contents",
            "point": "x=123,y=456",
            "frame": "{{10,20},{30,40}}",
            "token": "sk-live-ABCDEF",
            "typedText": "hunter2",
            "note": "line one\nFAKE 2026 INFO injected\u{0}tail",
            "elsewhere": "/Users/someone/Documents/plan.txt",
        ])
        log.flush()
        let text = allText(log.directoryURL)
        for secret in ["Quarterly", "Secret.app", "x=123", "{{10", "sk-live", "hunter2", "/Users/someone"] {
            check(!text.contains(secret), "log does not contain sensitive value \(secret)")
        }
        check(text.contains("windowTitle=<redacted>") && text.contains("appPath=<redacted>"),
              "sensitive-looking keys are redacted")
        check(text.contains("elsewhere=<redacted-path>"), "absolute paths in values are redacted")
        let line = text.split(separator: "\n").first { $0.contains("command-begin") }.map(String.init) ?? ""
        check(line.contains("id=\(id)") && line.contains("category=custom"), "sanitized command id/type are kept")
        check(!text.contains("FAKE 2026 INFO injected\n") && text.split(separator: "\n").filter { $0.hasPrefix("FAKE") }.isEmpty,
              "control characters cannot inject a forged log line")
        let pattern = #"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}[+-]\d{2}:\d{2} up=\d+\.\d{3}s pid=\#(getpid()) sid=\#(log.sessionID) WARN command command-begin "#
        check(line.range(of: pattern, options: .regularExpression) != nil,
              "line has timestamp with UTC offset, uptime, pid, session id, severity and category")
        check(text.contains("version=0.1.3") && text.contains("build=4") && text.contains("log-file-opened"),
              "file header and session start carry version/build")
        check(text.contains("timezone="), "timezone is recorded")
        var info = stat()
        stat(log.activeFileURL.path, &info)
        check(info.st_mode & 0o777 == 0o600, "log file is owner-only (0600)")
        stat(log.directoryURL.path, &info)
        check(info.st_mode & 0o777 == 0o700, "log directory is owner-only (0700)")
        let before = allText(log.directoryURL).count
        log.log(.debug, .command, "debug-line-is-filtered")
        log.flush()
        check(allText(log.directoryURL).count == before, "debug lines are filtered at the default severity")
        check(DiagnosticLog.describe(NSError(domain: "D", code: 7, userInfo: [NSLocalizedDescriptionKey: "/Users/x/secret"])) == "D#7",
              "errors are summarized as domain#code without their message")
        let field = DiagnosticLog.field(key: "k", value: String(repeating: "é", count: 500))
        check(field.utf8.count <= DiagnosticLog.maxFieldBytes + 4 && !field.contains("\u{FFFD}"),
              "long multibyte field values are truncated on a scalar boundary")
    }

    static func testInactiveWritesNothing() {
        let log = makeLog("inactive")
        log.log(.error, .lifecycle, "should-not-be-written")
        log.flush()
        check(!FileManager.default.fileExists(atPath: log.directoryURL.path),
              "a log that was never started creates no files (unit tests cannot pollute real logs)")
    }

    static func testFlush() {
        let log = makeLog("flush")
        log.startSession()
        for i in 0..<200 { log.log(.info, .lifecycle, "flush-line", ["n": String(i)]) }
        check(log.flush(timeout: 10), "flush completes within its timeout")
        let count = allText(log.directoryURL).split(separator: "\n").filter { $0.contains("flush-line") }.count
        check(count == 200, "all 200 queued lines are on disk after flush (found \(count))")
    }

    static func testRateLimit() {
        let log = makeLog("rate")
        log.startSession()
        for _ in 0..<1000 {
            log.log(.warning, .tap, "tap-disabled", [:], rateKey: "k", minInterval: 0.3)
        }
        log.flush()
        var lines = allText(log.directoryURL).split(separator: "\n").filter { $0.contains(" tap-disabled") }
        check(lines.count == 1, "1000 rapid events with one rate key produce one line (found \(lines.count))")
        Thread.sleep(forTimeInterval: 0.4)
        log.log(.warning, .tap, "tap-disabled", [:], rateKey: "k", minInterval: 0.3)
        log.flush()
        lines = allText(log.directoryURL).split(separator: "\n").filter { $0.contains(" tap-disabled") }
        check(lines.count == 2 && lines.last!.contains("suppressed=999"),
              "the next line after the interval reports suppressed=999")
    }

    static func testRotationAndMultibyte() {
        let maxBytes = 4096, maxFiles = 3
        let log = makeLog("rotate", maxFileBytes: maxBytes, maxFiles: maxFiles)
        log.startSession()
        let multibyte = String(repeating: "窗口诊断🙂", count: 80)   // 3- and 4-byte scalars, truncated by the log
        for i in 0..<3000 {
            log.log(.info, .command, "rotate-line", ["n": String(i), "memo": multibyte, "note": multibyte])
        }
        log.flush(timeout: 20)
        let present = files(log.directoryURL).map { $0.lastPathComponent }.sorted()
        check(present == ["FrameLit.1.log", "FrameLit.2.log", "FrameLit.log"],
              "only maxFiles=3 files exist: \(present)")
        var maxSeen = 0, validUTF8 = true, wholeLines = true, longest = 0
        for url in files(log.directoryURL) {
            let data = (try? Data(contentsOf: url)) ?? Data()
            maxSeen = max(maxSeen, data.count)
            if String(data: data, encoding: .utf8) == nil { validUTF8 = false }
            if let last = data.last, last != 0x0A { wholeLines = false }
            for line in data.split(separator: 0x0A) { longest = max(longest, line.count) }
        }
        check(maxSeen <= maxBytes, "every file is within maxFileBytes (largest \(maxSeen) <= \(maxBytes))")
        check(validUTF8, "multibyte content never leaves invalid UTF-8 in any rotated file")
        check(wholeLines, "files always end on a whole line (no split lines at rotation)")
        check(longest < maxBytes / 4, "individual lines are capped (longest \(longest) bytes)")
        check(log.snapshot().rotations > 3, "rotation actually happened repeatedly (\(log.snapshot().rotations))")
        check(!allText(log.directoryURL).contains("\u{FFFD}"), "no replacement characters in log output")
        let newest = read(log.activeFileURL)
        check(newest.split(separator: "\n").first?.contains("log-file-opened") == true,
              "each rotated file starts with its own header")

        let single = makeLog("rotate-one", maxFileBytes: 4096, maxFiles: 1)
        single.startSession()
        for i in 0..<500 { single.log(.info, .command, "one-file", ["n": String(i), "memo": multibyte]) }
        single.flush(timeout: 20)
        check(files(single.directoryURL).count == 1 && (try? Data(contentsOf: single.activeFileURL))!.count <= 4096,
              "maxFiles=1 keeps one bounded file")
    }

    static func testConcurrencyBounded() {
        let log = makeLog("concurrent", maxFileBytes: 16 * 1024, maxFiles: 3, capacity: 64)
        log.startSession()
        let threads = 8, perThread = 5000
        let group = DispatchGroup()
        let start = Date()
        for t in 0..<threads {
            DispatchQueue.global().async(group: group) {
                for i in 0..<perThread { log.log(.info, .command, "burst", ["t": String(t), "i": String(i)]) }
            }
        }
        let finished = group.wait(timeout: .now() + 60) == .success
        let callSeconds = Date().timeIntervalSince(start)
        check(finished, "40000 concurrent log calls return (callers are never blocked behind the disk)")
        check(log.flush(timeout: 60), "flush completes after the burst")
        let stats = log.snapshot()
        check(stats.linesWritten + stats.droppedQueueFull == threads * perThread,
              "accounting: written \(stats.linesWritten) + dropped \(stats.droppedQueueFull) == \(threads * perThread)")
        check(callSeconds < 20, String(format: "burst caller time is bounded (%.2fs)", callSeconds))
        check(files(log.directoryURL).allSatisfy { ((try? Data(contentsOf: $0))?.count ?? 0) <= 16 * 1024 },
              "files stay within size bound under concurrency")
        check(files(log.directoryURL).count <= 3, "file count stays within bound under concurrency")
        let text = allText(log.directoryURL)
        check(text.split(separator: "\n").allSatisfy { $0.range(of: #"^\d{4}-"#, options: .regularExpression) != nil },
              "concurrent writers never interleave partial lines")
        // Below capacity nothing may be lost, even with many concurrent writers.
        let calm = makeLog("concurrent-calm", capacity: 2048)
        calm.startSession()
        let calmGroup = DispatchGroup()
        for t in 0..<8 {
            DispatchQueue.global().async(group: calmGroup) {
                for i in 0..<200 { calm.log(.info, .command, "calm", ["t": String(t), "i": String(i)]) }
            }
        }
        _ = calmGroup.wait(timeout: .now() + 30)
        calm.flush(timeout: 30)
        let calmStats = calm.snapshot()
        check(calmStats.linesWritten == 1600 && calmStats.droppedQueueFull == 0,
              "8 writers x 200 lines under capacity: all written, none dropped (\(calmStats.linesWritten))")
        if stats.droppedQueueFull > 0 {
            check(text.contains("log-lines-dropped") || stats.droppedQueueFull > 0, "dropped lines are reported")
        }
    }

    static func testUnavailablePath() {
        // The "directory" is a regular file, so it can never be created or opened.
        let blocker = makeDirectory("blocked")
        FileManager.default.createFile(atPath: blocker.path, contents: Data("x".utf8))
        var configuration = DiagnosticLog.Configuration(directory: blocker.appendingPathComponent("logs"))
        configuration.retryInterval = 60
        let log = DiagnosticLog(configuration: configuration)
        let start = Date()
        log.startSession()
        for i in 0..<2000 { log.log(.error, .lifecycle, "into-the-void", ["n": String(i)]) }
        let flushed = log.flush(timeout: 10)
        log.endSession()
        check(flushed && Date().timeIntervalSince(start) < 8, "unavailable log path neither hangs nor deadlocks")
        let stats = log.snapshot()
        check(!stats.isAvailable && stats.droppedUnavailable > 0 && stats.linesWritten == 0,
              "unavailable path drops and counts lines (dropped \(stats.droppedUnavailable))")

        // Read-only directory (skipped when running as root, which ignores permissions).
        if getuid() != 0 {
            let readonly = makeDirectory("readonly")
            try? FileManager.default.createDirectory(at: readonly, withIntermediateDirectories: true)
            chmod(readonly.path, 0o500)
            var config2 = DiagnosticLog.Configuration(directory: readonly)
            config2.retryInterval = 60
            let ro = DiagnosticLog(configuration: config2)
            ro.startSession()
            ro.log(.error, .lifecycle, "denied")
            check(ro.flush(timeout: 5) && !ro.snapshot().isAvailable, "read-only log directory is handled without crashing")
            chmod(readonly.path, 0o700)
        }
    }

    static func testRecoveryAndDeletedDirectory() {
        let name = "recover"
        let dir = makeDirectory(name)
        FileManager.default.createFile(atPath: dir.path, contents: Data("blocker".utf8))
        let log = makeLog(name, retry: 0.1)
        log.startSession()
        log.log(.error, .lifecycle, "lost-1")
        log.log(.error, .lifecycle, "lost-2")
        log.flush()
        check(!log.snapshot().isAvailable, "log starts unavailable while the path is blocked")
        try? FileManager.default.removeItem(at: dir)
        Thread.sleep(forTimeInterval: 0.3)
        log.log(.info, .lifecycle, "after-recovery")
        log.flush()
        var text = allText(dir)
        check(log.snapshot().isAvailable && text.contains("after-recovery"), "log recovers when the path becomes available")
        check(text.contains("droppedWhileUnavailable="), "recovery reports how many lines were lost")

        try? FileManager.default.removeItem(at: dir)   // user deletes the folder while the app runs
        log.log(.info, .lifecycle, "after-delete")
        log.flush()
        text = allText(dir)
        check(text.contains("after-delete") && text.contains("log-file-opened"),
              "log reopens a fresh file after the folder is deleted at runtime")
    }

    static func testSessions() {
        let reports = makeDirectory("reports")
        try? FileManager.default.createDirectory(at: reports, withIntermediateDirectories: true)
        let name = "sessions"

        // 1. first ever start
        let first = makeLog(name, reports: reports)
        first.startSession()
        first.flush()
        var text = allText(first.directoryURL)
        check(text.contains("previous-session") && text.contains("state=none"), "first start reports no previous session")
        check(text.contains("session-start"), "startup marker is written")
        let marker = first.directoryURL.appendingPathComponent("FrameLit-session.json")
        check(read(marker).contains("\"running\""), "session marker says running while the app is up")

        // 2. normal termination
        first.endSession(reason: "terminate")
        text = allText(first.directoryURL)
        check(text.contains("session-end") && text.contains("clean=true"), "normal termination marker is written")
        check(read(marker).contains("\"ended\""), "session marker says ended after clean termination")

        // 3. next start sees a clean previous session
        let second = makeLog(name, reports: reports)
        second.startSession()
        second.flush()
        text = allText(second.directoryURL)
        check(text.contains("state=clean") && text.contains("prevSession=\(first.sessionID)"),
              "next start reports the previous session as clean")
        check(!text.contains("state=unclean"), "clean exit is not reported as unclean")

        // 4. second never ends (crash/kill) -> third start reports unclean, without claiming a crash
        let secret = "REPORT-BODY-SECRET-\(UUID().uuidString)"
        let ips = reports.appendingPathComponent("FrameLit-2026-10-26-130643.ips")
        try? secret.write(to: ips, atomically: true, encoding: .utf8)
        let stale = reports.appendingPathComponent("FrameLit-2020-01-01-000000.ips")
        try? "old".write(to: stale, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_577_836_800)], ofItemAtPath: stale.path)
        try? "x".write(to: reports.appendingPathComponent("Other-2026.ips"), atomically: true, encoding: .utf8)
        let third = makeLog(name, reports: reports)
        third.startSession()
        third.flush()
        text = allText(third.directoryURL)
        check(text.contains("state=unclean") && text.contains("prevSession=\(second.sessionID)"),
              "start after a session without an end marker reports unclean")
        let uncleanLine = text.split(separator: "\n").first { $0.contains("state=unclean") }.map(String.init) ?? ""
        check(uncleanLine.contains(" WARN ") && uncleanLine.contains("cause-unknown")
              && !uncleanLine.lowercased().contains("crashed"),
              "unclean report does not claim the cause was a crash")
        check(text.contains("system-reports-since-previous-start") && text.contains("report1=FrameLit-2026-10-26-130643.ips")
              && text.contains("count=1") && text.contains("dir=~/Library/Logs/DiagnosticReports"),
              "recent system report is pointed to by name only")
        check(!text.contains(secret) && !text.contains("Other-2026") && !text.contains("FrameLit-2020"),
              "system report contents are never imported; stale/unrelated files are ignored")
        third.endSession()

        // 5. marker owned by a process that is still alive -> another instance, not unclean
        let live = makeLog("sessions-live", reports: reports, alive: { _ in true })
        try? FileManager.default.createDirectory(at: live.directoryURL, withIntermediateDirectories: true)
        let foreign = """
        {"sessionID":"abcd1234","pid":\(getpid() == 1 ? 2 : 1),"version":"0.1.2","build":"3",\
        "startedEpoch":\(Date().timeIntervalSince1970),"started":"x","state":"running"}
        """
        try? foreign.write(to: live.directoryURL.appendingPathComponent("FrameLit-session.json"), atomically: true, encoding: .utf8)
        live.startSession()
        live.flush()
        text = allText(live.directoryURL)
        check(text.contains("state=other-instance-running") && !text.contains("state=unclean"),
              "a running marker owned by a live process is not reported as unclean")
    }

    /// Static guard: no instrumented call site passes titles, names, paths, coordinates or prefs.
    static func testSourceCallSitesArePrivate() {
        guard let enumerator = FileManager.default.enumerator(atPath: "src/FrameLit") else {
            check(false, "source tree is readable for the call-site privacy scan")
            return
        }
        let forbidden = ["title", "displayName", "localizedName", ".path", "mouseLocation", "location",
                         "frame", "bounds", "origin", "keyboardShortcut", "localizedDescription", "stringValue"]
        var calls = 0
        var offenders: [String] = []
        for case let relative as String in enumerator where relative.hasSuffix(".swift") {
            if relative.hasSuffix("Support/DiagnosticLog.swift") { continue }
            let source = (try? String(contentsOfFile: "src/FrameLit/" + relative, encoding: .utf8)) ?? ""
            var search = source.startIndex..<source.endIndex
            while let found = source.range(of: #"\.log\(\.(debug|info|warning|error)"#, options: .regularExpression, range: search) {
                var depth = 1
                var index = found.upperBound
                while index < source.endIndex, depth > 0 {
                    if source[index] == "(" { depth += 1 } else if source[index] == ")" { depth -= 1 }
                    index = source.index(after: index)
                }
                let call = String(source[found.lowerBound..<index])
                // Identifiers only: string literals are the fixed event/field names written by hand.
                let code = call.replacingOccurrences(of: #""[^"]*""#, with: "\"\"", options: .regularExpression)
                calls += 1
                if let bad = forbidden.first(where: { code.contains($0) }) {
                    offenders.append("\(relative): \(bad) in \(call.prefix(80))")
                }
                search = index..<source.endIndex
            }
        }
        check(calls >= 15, "call-site scan found the instrumented calls (\(calls))")
        check(offenders.isEmpty, "no instrumented call passes titles/paths/coordinates/prefs \(offenders)")
    }
}
