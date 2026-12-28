// HotKeyCenter.swift
// FrameLit

import AppKit
import Carbon.HIToolbox
import Foundation
import os

private let log = Logger(subsystem: "com.xxkingstuggle.FrameLit", category: "shortcuts")

/// One registered hot key.
private final class HotKeyRegistration {
    let command: CommandSpec
    let axis: CommandAxis
    var ref: EventHotKeyRef?

    init(command: CommandSpec, axis: CommandAxis) {
        self.command = command
        self.axis = axis
    }
}

final class HotKeyCenter {

    /// Called on the main thread when a registered shortcut fires.
    var onTrigger: ((CommandSpec, CommandAxis) -> Void)?

    /// Only the command list for the active screen's orientation is registered.
    /// Hot keys are suspended while one of FrameLit's own windows is frontmost.
    private(set) var registered = false

    private var registrations: [UInt32: HotKeyRegistration] = [:]
    private var nextID: UInt32 = 1
    private var eventHandler: EventHandlerRef?
    private var horizontalCommands: [CommandSpec] = []
    private var verticalCommands: [CommandSpec] = []
    private let registrationAttempt: ((CommandSpec, CommandAxis) -> Bool)?
    private let currentAxisProvider: (() -> CommandAxis)?
    private let recordRegistrationFailureLog: (CommandSpec, OSStatus?) -> Void
    private var registrationFailures: [CommandSpec] = []
    private var previouslyFailedCommandIDs: Set<UUID> = []
    private(set) var activeAxis: CommandAxis = .horizontal
    private var isSuspended = false
    private var screenChangeObserver: NSObjectProtocol?

    /// Reports commands whose global shortcut Carbon refused to register.
    /// A single refresh reports all new failures together.
    var onRegistrationFailures: (([CommandSpec]) -> Void)?

    private static let signature: OSType = 0x464C4954 // 'FLIT'

    init(registrationAttempt: ((CommandSpec, CommandAxis) -> Bool)? = nil,
         currentAxisProvider: (() -> CommandAxis)? = nil,
         recordRegistrationFailure: ((CommandSpec, OSStatus?) -> Void)? = nil,
         installSystemEventHandler: Bool = true,
         observeScreenChanges: Bool = true) {
        self.registrationAttempt = registrationAttempt
        self.currentAxisProvider = currentAxisProvider
        self.recordRegistrationFailureLog = recordRegistrationFailure ?? { command, status in
            DiagnosticLog.shared.log(.error, .command, "shortcut-registration-failed",
                                     ["id": command.id.uuidString,
                                      "reason": status.map(String.init) ?? "registration-rejected"])
        }
        if installSystemEventHandler { installHandler() }
        if observeScreenChanges {
            screenChangeObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil,
                queue: .main) { [weak self] _ in
                    self?.refreshAxisForCurrentScreen()
                }
        }
    }

    deinit {
        if let screenChangeObserver {
            NotificationCenter.default.removeObserver(screenChangeObserver)
        }
        unregisterAll()
        if let eventHandler {
            RemoveEventHandler(eventHandler)
        }
    }

    // MARK: Registration

    /// Keep both preference lists, but register only the list matching the
    /// current screen orientation, as the shipping app does. Replaces registrations
    /// when preferences change ("Reload" in `ShortcutsConductor`).
    func register(horizontal: [CommandSpec], vertical: [CommandSpec]) {
        horizontalCommands = horizontal
        verticalCommands = vertical
        activeAxis = currentScreenAxis()
        replaceRegistrations()
    }

    /// Drop registrations while one of FrameLit's own windows is key, so the
    /// app's menus and text fields receive those combinations instead.
    func setSuspended(_ suspended: Bool) {
        let newAxis = currentScreenAxis()
        guard suspended != isSuspended || newAxis != activeAxis else { return }
        isSuspended = suspended
        activeAxis = newAxis
        replaceRegistrations()
    }

    /// The source compares the frontmost application's PID with its own before
    /// disabling global shortcuts. Unsupported third-party apps must not pause
    /// the registered shortcuts.
    static func shouldSuspend(frontmostPID: pid_t?, ownPID: pid_t) -> Bool {
        frontmostPID == ownPID
    }

    /// Orientation routing recovered from `ShortcutsConductor.currentAxis`.
    static func axis(isPortrait: Bool) -> CommandAxis {
        isPortrait ? .vertical : .horizontal
    }

    /// Select one list so the identical default chords on the two axes never
    /// compete for Carbon registration.
    static func commands(for axis: CommandAxis,
                         horizontal: [CommandSpec],
                         vertical: [CommandSpec]) -> [CommandSpec] {
        axis == .vertical ? vertical : horizontal
    }

    /// Whether the current state should have active Carbon registrations.
    static func shouldRegister(suspended: Bool, commandCount: Int) -> Bool {
        !suspended && commandCount > 0
    }

    func refreshAxisForCurrentScreen() {
        let newAxis = currentScreenAxis()
        guard newAxis != activeAxis else { return }
        activeAxis = newAxis
        replaceRegistrations()
    }

    private func currentScreenAxis() -> CommandAxis {
        if let currentAxisProvider { return currentAxisProvider() }
        let screen = NSScreen.main ?? NSScreen.screens.first
        return Self.axis(isPortrait: screen?.isInPortrait ?? false)
    }

    private func replaceRegistrations() {
        unregisterAll()
        registrationFailures = []
        let commands = Self.commands(for: activeAxis,
                                     horizontal: horizontalCommands,
                                     vertical: verticalCommands)
        if Self.shouldRegister(suspended: isSuspended,
                               commandCount: commands.count) {
            for command in commands {
                register(command, axis: activeAxis)
            }
        }
        registered = !registrations.isEmpty
        let currentFailureIDs = Set(registrationFailures.map(\.id))
        let newlyFailed = registrationFailures.filter {
            !previouslyFailedCommandIDs.contains($0.id)
        }
        previouslyFailedCommandIDs = currentFailureIDs
        if !newlyFailed.isEmpty { onRegistrationFailures?(newlyFailed) }
    }

    private func register(_ command: CommandSpec, axis: CommandAxis) {
        guard let feature = command.keyboardShortcut,
              feature.available, feature.enabled,
              let shortcut = feature.shortcut,
              command.isDivider == false else { return }

        let ref: EventHotKeyRef?
        if let registrationAttempt {
            guard registrationAttempt(command, axis) else {
                recordRegistrationFailure(command, status: nil)
                return
            }
            ref = nil
        } else {
            var carbonRef: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: Self.signature, id: nextID)
            let status = RegisterEventHotKey(UInt32(shortcut.carbonKeyCode),
                                             UInt32(shortcut.carbonModifiers),
                                             hotKeyID,
                                             GetApplicationEventTarget(),
                                             0,
                                             &carbonRef)
            guard status == noErr, let carbonRef else {
                recordRegistrationFailure(command, status: status)
                return
            }
            ref = carbonRef
        }
        let registration = HotKeyRegistration(command: command, axis: axis)
        registration.ref = ref
        registrations[nextID] = registration
        log.debug("Registered shortcut \(command.id.uuidString, privacy: .public) for axis \(axis.rawValue, privacy: .public)")
        nextID += 1
    }

    private func recordRegistrationFailure(_ command: CommandSpec, status: OSStatus?) {
        if let status {
            log.error("Shortcut registration failed for \(command.id.uuidString, privacy: .public) (status \(status, privacy: .public))")
        } else {
            log.error("Shortcut registration failed for \(command.id.uuidString, privacy: .public)")
        }
        recordRegistrationFailureLog(command, status)
        registrationFailures.append(command)
    }

    func unregisterAll() {
        for registration in registrations.values {
            if let ref = registration.ref {
                UnregisterEventHotKey(ref)
            }
        }
        registrations.removeAll()
        registered = false
    }

    /// True when the combination is already used by another command, which the
    /// shortcut editor reports as "This combination is taken".
    func isTaken(_ shortcut: KeyboardShortcutSpec,
                 excluding commandID: UUID?,
                 axis: CommandAxis? = nil) -> Bool {
        let resolvedAxis = axis ?? activeAxis
        let commands = Self.commands(for: resolvedAxis,
                                     horizontal: horizontalCommands,
                                     vertical: verticalCommands)
        return commands.contains { command in
            command.id != commandID
                && !command.isDivider
                && command.keyboardShortcut?.enabled == true
                && command.keyboardShortcut?.shortcut == shortcut
        }
    }

    // MARK: Carbon plumbing

    private func installHandler() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        let callback: EventHandlerUPP = { _, event, userData in
            guard let userData, let event else { return OSStatus(eventNotHandledErr) }
            let center = Unmanaged<HotKeyCenter>.fromOpaque(userData).takeUnretainedValue()
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(event,
                                           EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID),
                                           nil,
                                           MemoryLayout<EventHotKeyID>.size,
                                           nil,
                                           &hotKeyID)
            guard status == noErr, hotKeyID.signature == HotKeyCenter.signature else {
                return OSStatus(eventNotHandledErr)
            }
            center.fire(id: hotKeyID.id)
            return noErr
        }
        InstallEventHandler(GetApplicationEventTarget(),
                            callback,
                            1,
                            &spec,
                            Unmanaged.passUnretained(self).toOpaque(),
                            &eventHandler)
    }

    private func fire(id: UInt32) {
        guard let registration = registrations[id] else { return }
        log.debug("Shortcut pressed: \(registration.command.id.uuidString, privacy: .public) in axis: \(registration.axis.rawValue, privacy: .public)")
        onTrigger?(registration.command, registration.axis)
    }
}
