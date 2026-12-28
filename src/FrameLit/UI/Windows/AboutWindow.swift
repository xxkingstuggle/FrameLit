// AboutWindow.swift
// FrameLit

import AppKit
import Foundation
import SwiftUI

final class AboutWindow: BaseWindow {

    static func make(delegate: AppDelegate) -> AboutWindow {
        let rect = NSRect(x: 0, y: 0, width: 528, height: 548)
        let window = AboutWindow(contentRect: rect,
                                 styleMask: [.titled, .closable, .fullSizeContentView],
                                 backing: .buffered,
                                 defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.level = .floating
        let host = NSHostingController(rootView: AboutWindowContainerView())
        host.sizingOptions = []
        window.contentViewController = host
        window.setContentSize(rect.size)
        return window
    }

}

enum AboutLinks {
    static let websiteURL = URL(string: "https://myzjx.com")!
    static let productURL = URL(string: "https://myzjx.com/software/framelit/")!
    static let githubURL = URL(string: "https://github.com/xxkingstuggle")!

    static func versionString() -> String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "0.3.0"
        let build = info?["CFBundleVersion"] as? String ?? "13"
        return "\(short) (\(build))"
    }

    static func shortVersionString() -> String {
        let info = Bundle.main.infoDictionary
        return info?["CFBundleShortVersionString"] as? String ?? "0.3.0"
    }
}

private struct AboutWindowContainerView: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        AboutGlassView(compact: true)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.top, 26)
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
            .containerBackground(
                reduceTransparency
                    ? AnyShapeStyle(Color(nsColor: .windowBackgroundColor))
                    : AnyShapeStyle(.thinMaterial),
                for: .window
            )
    }
}

/// Shared Liquid Glass About view rendered inside both `AboutWindow` and the Settings About pane.
struct AboutGlassView: View {
    var compact: Bool = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var appIcon: NSImage {
        NSImage(named: "AppIcon") ?? NSApp.applicationIconImage
    }

    var body: some View {
        GlassEffectContainer(spacing: 16) {
            VStack(spacing: compact ? 14 : 18) {
                Image(nsImage: appIcon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: compact ? 76 : 88, height: compact ? 76 : 88)
                    .shadow(color: .black.opacity(0.18), radius: 10, x: 0, y: 4)

                VStack(spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(Localization.string("about:window.text.title"))
                            .font(.system(size: compact ? 24 : 28, weight: .bold))
                        Text("v\(AboutLinks.versionString())")
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3)
                            .modifier(LiquidGlassPillModifier(reduceTransparency: reduceTransparency))
                    }

                    Text(Localization.string("about:window.text.subtitle"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text(Localization.string("about:window.text.author"))
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("about.author")

                VStack(spacing: 10) {
                    Button {
                        NSWorkspace.shared.open(AboutLinks.websiteURL)
                    } label: {
                        Label(Localization.string("about:window.link.website"), systemImage: "globe")
                            .frame(minWidth: 196)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    .accessibilityIdentifier("about.link.website")

                    HStack(spacing: 10) {
                        Button {
                            NSWorkspace.shared.open(AboutLinks.productURL)
                        } label: {
                            Label(Localization.string("about:window.link.product"), systemImage: "sparkles")
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .buttonStyle(.glass)
                        .accessibilityIdentifier("about.link.product")

                        Button {
                            NSWorkspace.shared.open(AboutLinks.githubURL)
                        } label: {
                            Label(Localization.string("about:window.link.github"),
                                  systemImage: "chevron.left.forwardslash.chevron.right")
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .buttonStyle(.glass)
                        .accessibilityIdentifier("about.link.github")

                        Button {
                            NSWorkspace.shared.open(AppProperties.privacyPolicyURL ?? AboutLinks.productURL)
                        } label: {
                            Label(Localization.string("about:window.link.privacyPolicy"), systemImage: "hand.raised")
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .buttonStyle(.glass)
                        .accessibilityIdentifier("about.link.privacy")
                    }
                }
                .padding(.top, 2)

                Divider()
                    .padding(.horizontal, 12)

                VStack(spacing: 5) {
                    Text(Localization.string("about:window.text.provenanceNote"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(Localization.string("about:window.text.rights"))
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)

                    Text("\(Localization.string("about:window.text.copyright")) · myzjx.com")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, compact ? 24 : 34)
            .padding(.vertical, compact ? 22 : 30)
            .frame(maxWidth: compact ? 488 : 560)
            .modifier(LiquidGlassCardModifier(cornerRadius: 24, reduceTransparency: reduceTransparency))
        }
    }
}

struct LiquidGlassCardModifier: ViewModifier {
    let cornerRadius: CGFloat
    let reduceTransparency: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if reduceTransparency {
            content
                .background(Color(nsColor: .controlBackgroundColor), in: shape)
                .overlay(shape.strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75))
        } else {
            content
                .glassEffect(.regular, in: shape)
        }
    }
}

struct LiquidGlassPillModifier: ViewModifier {
    let reduceTransparency: Bool

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(Color(nsColor: .controlBackgroundColor), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.30), lineWidth: 0.75))
        } else {
            content
                .glassEffect(.regular, in: Capsule())
        }
    }
}
