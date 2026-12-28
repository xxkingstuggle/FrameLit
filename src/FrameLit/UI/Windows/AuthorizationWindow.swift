// AuthorizationWindow.swift
// FrameLit

import AppKit
import Foundation
import SwiftUI

final class AuthorizationWindow: BaseWindow {

    /// Action executed to request accessibility permission and open System Settings.
    /// Injectable so interaction regression tests can verify the authorization flow
    /// without touching real TCC state or launching System Settings.
    static var openAccessibilitySettings: () -> Void = {
        AXPermission.requestIfNeeded()
        AXPermission.openAccessibilityPreferences()
    }

    private var onAuthorizeHandler: (() -> Void)?

    static func make(onAuthorize: @escaping () -> Void) -> AuthorizationWindow {
        let rect = NSRect(x: 0, y: 0, width: 460, height: 448)
        let window = AuthorizationWindow(contentRect: rect,
                                         styleMask: [.titled, .closable, .fullSizeContentView],
                                         backing: .buffered,
                                         defer: false)
        window.title = Localization.string("authorization:window:title")
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.level = .normal
        window.onAuthorizeHandler = onAuthorize
        let host = NSHostingController(rootView: AuthorizationGlassView { [weak window] in
            window?.performAuthorize()
        })
        host.sizingOptions = []
        window.contentViewController = host
        window.setContentSize(rect.size)
        return window
    }

    func performAuthorize() {
        Self.openAccessibilitySettings()
        onAuthorizeHandler?()
        close()
    }
}

private struct AuthorizationGlassView: View {
    let onAuthorize: () -> Void
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var markdownSubtitle: AttributedString {
        let raw = Localization.string("authorization:window:subtitle")
        var options = AttributedString.MarkdownParsingOptions()
        options.interpretedSyntax = .inlineOnlyPreservingWhitespace
        return (try? AttributedString(markdown: raw, options: options)) ?? AttributedString(raw)
    }

    var body: some View {
        GlassEffectContainer(spacing: 16) {
            VStack(spacing: 18) {
                if let image = NSImage(named: "authorize-card") {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 268, height: 182)
                }

                Text(markdownSubtitle)
                    .font(.system(size: 13.5))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    onAuthorize()
                } label: {
                    Label(Localization.string("authorization:window:action"), systemImage: "lock.shield")
                        .padding(.horizontal, 8)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("authorizeButton")
            }
            .padding(24)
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
