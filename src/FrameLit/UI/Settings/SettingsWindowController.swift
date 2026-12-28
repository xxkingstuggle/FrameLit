// SettingsWindowController.swift
// FrameLit

import AppKit
import Combine
import Foundation
import SwiftUI

protocol SettingsWindowDelegate: AnyObject {
    func preferencesDidChange()
    func commandNameDidChange()
    func resetDefaults(_ scope: Preferences.ResetScope)
}

extension SettingsWindowDelegate {
    func commandNameDidChange() { preferencesDidChange() }
}

enum SidebarItem: String, CaseIterable, Hashable {
    case commands
    case preferences
    case about

    var symbolName: String {
        switch self {
        case .commands: return "rectangle.3.group"
        case .preferences: return "slider.horizontal.3"
        case .about: return "info.circle"
        }
    }

    var title: String {
        switch self {
        case .commands: return Localization.string("navigation:path.commands.title")
        case .preferences: return Localization.string("sidebar:item.preferences")
        case .about: return Localization.string("sidebar:item.about")
        }
    }
}

final class SettingsWindowController: NSWindowController {

    private let preferences: Preferences
    private weak var delegate: SettingsWindowDelegate?
    let viewModel: SettingsViewModel
    let hostingController: NSHostingController<FrameLitRootView>
    private var cancellables: Set<AnyCancellable> = []

    init(preferences: Preferences, delegate: SettingsWindowDelegate) {
        self.preferences = preferences
        self.delegate = delegate
        let vm = SettingsViewModel(preferences: preferences, delegate: delegate)
        self.viewModel = vm
        let rootView = FrameLitRootView(viewModel: vm)
        self.hostingController = NSHostingController(rootView: rootView)

        let initialRect = NSRect(x: 0, y: 0, width: 920, height: 660)
        let window = SettingsWindow(
            contentRect: initialRect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = Localization.string("settings:content.title.commands")
        window.toolbarStyle = .unified
        window.titlebarAppearsTransparent = true
        window.standardWindowButton(.zoomButton)?.isHidden = false
        window.standardWindowButton(.zoomButton)?.isEnabled = true
        hostingController.sizingOptions = [.minSize]
        window.contentViewController = hostingController
        window.setContentSize(NSSize(width: 920, height: 660))
        window.useGlassTitlebar()
        window.contentMinSize = NSSize(width: 800, height: 560)
        window.minSize = NSSize(width: 800, height: 560)
        window.center()

        super.init(window: window)
        window.delegate = self
        vm.parentWindow = window

        window.onReduceTransparencyChange = { [weak vm] reduced in
            vm?.reduceTransparencyOverride = reduced
        }
        vm.reduceTransparencyOverride = SettingsWindow.reduceTransparencyProvider()

        vm.$selection
            .receive(on: RunLoop.main)
            .sink { [weak self] selection in
                guard let self else { return }
                let pane = self.viewModel.activePane(for: selection)
                self.window?.title = Localization.string("settings:content.title.\(pane.rawValue)")
            }
            .store(in: &cancellables)
    }

    required init?(coder: NSCoder) { nil }
}

extension SettingsWindowController: NSWindowDelegate {
    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        NSSize(width: max(800, frameSize.width), height: max(560, frameSize.height))
    }

    func windowWillClose(_ notification: Notification) {
        viewModel.closeEnlargedGridEditor()
        window?.childWindows?.forEach { $0.close() }
        (delegate as? AppDelegate)?.settingsDidClose()
    }
}

/// Shared window class supporting native macOS 26/27 Liquid Glass hosting and
/// explicit Reduce Transparency fallback.
final class SettingsWindow: NSWindow {
    static var reduceTransparencyProvider: () -> Bool = {
        NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    }

    var onReduceTransparencyChange: ((Bool) -> Void)?
    private var displayOptionsObserver: NSObjectProtocol?

    deinit {
        if let displayOptionsObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(displayOptionsObserver)
        }
    }

    func useGlassTitlebar() {
        styleMask.insert(.fullSizeContentView)
        titlebarAppearsTransparent = true
        if displayOptionsObserver == nil {
            displayOptionsObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                guard let self else { return }
                self.updateGlass(isKey: self.isKeyWindow)
            }
        }
        updateGlass(isKey: isKeyWindow)
    }

    override func becomeKey() {
        super.becomeKey()
        updateGlass(isKey: true)
    }

    override func resignKey() {
        super.resignKey()
        updateGlass(isKey: false)
    }

    func refreshGlassState() {
        updateGlass(isKey: isKeyWindow)
    }

    private func updateGlass(isKey: Bool) {
        let reduced = Self.reduceTransparencyProvider()
        onReduceTransparencyChange?(reduced)
        if let surface = contentView as? SettingsWindowSurface {
            let allowGlass = isKey && !reduced
            surface.showsGlass = allowGlass
            backgroundColor = allowGlass ? .clear : SettingsDesign.window
            isOpaque = !allowGlass
        } else if reduced {
            backgroundColor = .windowBackgroundColor
            isOpaque = true
        } else {
            backgroundColor = nil
        }
    }

    override func cancelOperation(_ sender: Any?) {
        performClose(nil)
    }
}
