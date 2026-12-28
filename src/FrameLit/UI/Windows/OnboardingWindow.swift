// OnboardingWindow.swift
// FrameLit

import AppKit
import Foundation
import SwiftUI

final class OnboardingConductor {

    private let preferences: Preferences

    /// Mirrors the onboarding pulse flags.
    private(set) var pulseStatusItemButton = false
    private(set) var pulseStatusMenuItem = false
    private(set) var pulseCommandsSidebarItem = false

    private(set) var window: OnboardingWindow?

    init(preferences: Preferences) {
        self.preferences = preferences
    }

    /// Show onboarding only on a genuinely fresh install.
    func startIfNeeded() {
        guard preferences.freshStart else { return }
        NSLog("Onboarding has started.")
        startPulses()
        show()
    }

    func show() {
        if window == nil {
            let created = OnboardingWindow(onFinish: { [weak self] in
                self?.finish()
            })
            created.onClose = { [weak self] in
                self?.handleWindowClosed()
            }
            window = created
        }
        applyDockIconPreference()
        guard let window else { return }
        window.center()
        AppDelegate.presentWindow(window)
        NSLog("Onboarding window shown: %@ visible=%d key=%d",
              NSStringFromRect(window.frame),
              window.isVisible ? 1 : 0,
              window.isKeyWindow ? 1 : 0)
    }

    private func startPulses() {
        pulseStatusItemButton = true
        pulseStatusMenuItem = true
        pulseCommandsSidebarItem = true
    }

    private func finish() {
        let closingWindow = window
        window = nil
        resetOnboardingState()
        closingWindow?.close()
    }

    private func handleWindowClosed() {
        window = nil
        resetOnboardingState()
    }

    private func resetOnboardingState() {
        pulseStatusItemButton = false
        pulseStatusMenuItem = false
        pulseCommandsSidebarItem = false
        preferences.freshStart = false
        applyDockIconPreference()
    }

    private func applyDockIconPreference() {
        DockIconActivationPolicy.apply(hideDockIcon: preferences.hideDockIcon) {
            NSApp.setActivationPolicy($0)
        }
    }
}

final class OnboardingWindow: BaseWindow {

    private let onFinish: () -> Void

    init(onFinish: @escaping () -> Void) {
        self.onFinish = onFinish
        let rect = NSRect(x: 0, y: 0, width: 480, height: 484)
        super.init(contentRect: rect,
                   styleMask: [.titled, .closable, .fullSizeContentView],
                   backing: .buffered,
                   defer: false)
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        isMovableByWindowBackground = true
        level = .normal
        let host = NSHostingController(rootView: OnboardingGlassView(onFinish: onFinish))
        host.sizingOptions = []
        contentViewController = host
        setContentSize(rect.size)
    }
}

private struct OnboardingGlassView: View {
    let onFinish: () -> Void
    @State private var page = 0
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        GlassEffectContainer(spacing: 16) {
            VStack(spacing: 18) {
                Text(Localization.string("welcome:title"))
                    .font(.system(size: 26, weight: .bold))

                if page == 0 {
                    VStack(spacing: 12) {
                        if let laptop = NSImage(named: "laptop-areas") {
                            Image(nsImage: laptop)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 244, height: 126)
                        }
                        if let logo = NSImage(named: "logo-example") {
                            Image(nsImage: logo)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 28, height: 28)
                        }
                    }
                } else if let menuIcon = NSImage(named: "menu-bar") {
                    Image(nsImage: menuIcon)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 44, height: 44)
                        .padding(.vertical, 20)
                }

                Text(Localization.string("welcome:subtitle.\(page)"))
                    .font(.system(size: 13.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    if page == 0 {
                        withAnimation(.smooth(duration: 0.22)) { page = 1 }
                    } else {
                        onFinish()
                    }
                } label: {
                    Text(Localization.string(page == 0 ? "welcome:continue.title" : "welcome:getStarted.title"))
                        .frame(minWidth: 140)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
            }
            .padding(28)
            .frame(maxWidth: .infinity)
            .modifier(LiquidGlassCardModifier(cornerRadius: 24, reduceTransparency: reduceTransparency))
        }
        .padding(.top, 28)
        .padding(.horizontal, 20)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .containerBackground(
            reduceTransparency
                ? AnyShapeStyle(Color(nsColor: .windowBackgroundColor))
                : AnyShapeStyle(.thinMaterial),
            for: .window
        )
    }
}
