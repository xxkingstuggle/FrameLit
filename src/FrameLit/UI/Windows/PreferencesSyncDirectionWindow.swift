// PreferencesSyncDirectionWindow.swift
// FrameLit

import AppKit
import Foundation
import SwiftUI

final class PreferencesSyncDirectionWindow: BaseWindow {

    enum Direction {
        case fromICloud
        case fromThisMac
    }

    static func make(onChoose: @escaping (Direction) -> Void,
                     onCancel: @escaping () -> Void) -> PreferencesSyncDirectionWindow {
        let rect = NSRect(x: 0, y: 0, width: 512, height: 360)
        let window = PreferencesSyncDirectionWindow(
            contentRect: rect,
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false)
        window.title = Localization.string("preferences:window.syncDirection.title")
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.level = .floating
        let host = NSHostingController(rootView: SyncDirectionGlassView(onChoose: onChoose, onCancel: onCancel))
        host.sizingOptions = []
        window.contentViewController = host
        window.setContentSize(rect.size)
        return window
    }
}

private struct SyncDirectionGlassView: View {
    let onChoose: (PreferencesSyncDirectionWindow.Direction) -> Void
    let onCancel: () -> Void
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        GlassEffectContainer(spacing: 14) {
            VStack(spacing: 16) {
                if let image = NSImage(named: "laptop-areas") {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 236, height: 120)
                }

                Text(Localization.string("preferences:window.syncDirection.subtitle"))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    Button(Localization.string("preferences:window.syncDirection.cancelAction.title")) {
                        onCancel()
                    }
                    .buttonStyle(.glass)

                    Button(Localization.string("preferences:window.syncDirection.secondaryAction.title")) {
                        onChoose(.fromThisMac)
                    }
                    .buttonStyle(.glass)

                    Button(Localization.string("preferences:window.syncDirection.primaryAction.title")) {
                        onChoose(.fromICloud)
                    }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
                }
                .padding(.top, 2)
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
