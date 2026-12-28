// PreferencesSignInWindow.swift
// FrameLit

import AppKit
import Foundation
import SwiftUI

final class PreferencesSignInWindow: BaseWindow {

    static func make(onClose: @escaping () -> Void) -> PreferencesSignInWindow {
        let rect = NSRect(x: 0, y: 0, width: 460, height: 304)
        let window = PreferencesSignInWindow(
            contentRect: rect,
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false)
        window.title = Localization.string("preferences:window.signIn.title")
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.level = .floating
        let host = NSHostingController(rootView: PreferencesSignInGlassView(onClose: onClose))
        host.sizingOptions = []
        window.contentViewController = host
        window.setContentSize(rect.size)
        return window
    }
}

private struct PreferencesSignInGlassView: View {
    let onClose: () -> Void
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        GlassEffectContainer(spacing: 14) {
            VStack(spacing: 14) {
                Image(systemName: "icloud.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(Color.accentColor)

                Text(Localization.string("preferences:window.signIn.title"))
                    .font(.system(size: 17, weight: .semibold))

                Text(Localization.string("preferences:window.signIn.subtitle"))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 10) {
                    Button(Localization.string("preferences:window.signIn.cancelAction.title")) {
                        onClose()
                    }
                    .buttonStyle(.glass)

                    Button(Localization.string("preferences:window.signIn.primaryAction.title")) {
                        if let url = AppProperties.appleAccountURL {
                            NSWorkspace.shared.open(url)
                        }
                        onClose()
                    }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
                }
                .padding(.top, 4)
            }
            .padding(24)
            .frame(maxWidth: .infinity)
            .modifier(LiquidGlassCardModifier(cornerRadius: 24, reduceTransparency: reduceTransparency))
        }
        .padding(.top, 26)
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
