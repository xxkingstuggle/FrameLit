// LaunchAtLoginWindow.swift
// FrameLit

import AppKit
import Foundation
import SwiftUI

final class LaunchAtLoginWindow: BaseWindow {

    /// The user's answer.
    enum Answer {
        case addToLoginItems
        case dontAsk
    }

    static func make(onAnswer: @escaping (Answer) -> Void,
                     onClose: @escaping () -> Void) -> LaunchAtLoginWindow {
        let rect = NSRect(x: 0, y: 0, width: 460, height: 332)
        let window = LaunchAtLoginWindow(
            contentRect: rect,
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false)
        window.title = Localization.string("launchAtLogin:window:title")
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.level = .floating
        window.onClose = onClose
        let host = NSHostingController(rootView: LaunchAtLoginGlassView(onAnswer: onAnswer))
        host.sizingOptions = []
        window.contentViewController = host
        window.setContentSize(rect.size)
        return window
    }
}

private struct LaunchAtLoginGlassView: View {
    let onAnswer: (LaunchAtLoginWindow.Answer) -> Void
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        GlassEffectContainer(spacing: 14) {
            VStack(spacing: 14) {
                if let icon = NSImage(named: "commands") {
                    Image(nsImage: icon)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 48, height: 48)
                }

                Text(Localization.string("launchAtLogin:window:title"))
                    .font(.system(size: 18, weight: .semibold))

                Text(Localization.string("launchAtLogin:window:subtitle"))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 10) {
                    Button(Localization.string("launchAtLogin:window:cancelAction.title")) {
                        onAnswer(.dontAsk)
                    }
                    .buttonStyle(.glass)

                    Button(Localization.string("launchAtLogin:window:primaryAction.title")) {
                        onAnswer(.addToLoginItems)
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
