import AppKit
import Combine
import SwiftUI

final class EnlargedGridViewModel: ObservableObject {
    @Published var command: CommandSpec
    @Published var preset: GridPreset
    @Published var previewFrame: GridFrame?

    init(command: CommandSpec, preset: GridPreset) {
        self.command = command
        self.preset = preset
    }

    var canReset: Bool {
        CommandDefaults.bundled(axis: command.axis).contains { $0.id == command.id }
    }

    var activeFrame: GridFrame? {
        previewFrame ?? command.targetArea?.area?.segments.first?.frame
    }
}

/// A second editor for the current command. Only completed grid gestures write
/// the command; resizing the native window changes presentation geometry alone.
final class EnlargedGridWindowController: NSWindowController, NSWindowDelegate {
    var onChange: ((CommandSpec) -> Void)?
    var onPresetChange: ((GridPreset) -> Void)?
    var onReset: (() -> Void)?
    var onRemoveSegment: ((Int) -> Void)?
    var onClose: (() -> Void)?

    let grid: AreaGridView
    private let viewModel: EnlargedGridViewModel
    private var parentCloseObserver: NSObjectProtocol?

    init(command: CommandSpec, preset: GridPreset) {
        self.viewModel = EnlargedGridViewModel(command: command, preset: preset)
        grid = AreaGridView(axis: command.axis, command: command)
        grid.preset = preset
        let window = SettingsWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 828),
                                    styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                    backing: .buffered, defer: false)
        window.title = Localization.string("gridEditor:title")
        window.identifier = NSUserInterfaceItemIdentifier("gridEditor.window")
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .unified
        window.contentMinSize = NSSize(width: 760, height: 540)
        super.init(window: window)
        window.delegate = self

        let rootView = EnlargedGridGlassView(
            viewModel: viewModel,
            grid: grid,
            onSelectPreset: { [weak self] selected in
                guard let self else { return }
                self.viewModel.preset = selected
                self.grid.preset = selected
                self.onPresetChange?(selected)
            },
            onReset: { [weak self] in self?.onReset?() },
            onDone: { [weak self] in self?.close() }
        )
        let host = NSHostingController(rootView: rootView)
        host.sizingOptions = []
        window.contentViewController = host
        window.setContentSize(NSSize(width: 1120, height: 828))
        window.center()
        // Native frame persistence includes both size and position, separately
        // from the settings window and from the command's target coordinates.
        window.setFrameUsingName("FrameLit.EnlargedGridEditor")
        window.setFrameAutosaveName("FrameLit.EnlargedGridEditor")

        grid.onChange = { [weak self] updated in
            self?.viewModel.command = updated
            self?.viewModel.previewFrame = nil
            self?.onChange?(updated)
        }
        grid.onRemoveSegment = { [weak self] index in self?.onRemoveSegment?(index) }
        grid.onPreviewChange = { [weak self] preview in
            self?.viewModel.previewFrame = preview
        }
    }

    required init?(coder: NSCoder) { nil }

    func followLifetime(of parent: NSWindow) {
        if let parentCloseObserver { NotificationCenter.default.removeObserver(parentCloseObserver) }
        parentCloseObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification,
                                                                     object: parent, queue: .main) { [weak self] _ in
            self?.close()
        }
    }

    deinit {
        if let parentCloseObserver { NotificationCenter.default.removeObserver(parentCloseObserver) }
    }

    func update(command: CommandSpec, preset: GridPreset) {
        viewModel.command = command
        viewModel.preset = preset
        viewModel.previewFrame = nil
        grid.update(axis: command.axis, command: command)
        grid.preset = preset
    }

    func selectPreset(at index: Int) {
        let presets = GridPreset.presets(for: viewModel.command.axis)
        guard presets.indices.contains(index) else { return }
        let selected = presets[index]
        viewModel.preset = selected
        grid.preset = selected
        onPresetChange?(selected)
    }

    func windowWillClose(_ notification: Notification) {
        window?.saveFrame(usingName: "FrameLit.EnlargedGridEditor")
        if let window { window.parent?.removeChildWindow(window) }
        onClose?()
    }
}

private struct EnlargedGridHostRepresentable: NSViewRepresentable {
    let grid: AreaGridView

    func makeNSView(context: Context) -> NSView {
        let wrapper = NSView()
        wrapper.translatesAutoresizingMaskIntoConstraints = false
        grid.removeFromSuperview()
        grid.translatesAutoresizingMaskIntoConstraints = false
        wrapper.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor),
            grid.topAnchor.constraint(equalTo: wrapper.topAnchor),
            grid.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor),
        ])
        return wrapper
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        grid.needsDisplay = true
    }
}

struct EnlargedGridGlassView: View {
    @ObservedObject var viewModel: EnlargedGridViewModel
    let grid: AreaGridView
    let onSelectPreset: (GridPreset) -> Void
    let onReset: () -> Void
    let onDone: () -> Void
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let presets = GridPreset.presets(for: viewModel.command.axis)
        let axisText = Localization.string("command:list:section.axis.title.\(viewModel.command.axis.rawValue)")
        let capsuleReadout = GridReadout.stageCapsuleText(for: viewModel.activeFrame, axis: viewModel.command.axis)

        GlassEffectContainer(spacing: 16) {
            VStack(spacing: 16) {
                HStack(spacing: 10) {
                    Text(viewModel.command.displayName)
                        .font(.system(size: 22, weight: .bold))
                        .lineLimit(1)

                    Text(axisText)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .modifier(LiquidGlassPillModifier(reduceTransparency: reduceTransparency))

                    Text(capsuleReadout)
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3)
                        .modifier(LiquidGlassPillModifier(reduceTransparency: reduceTransparency))

                    Spacer(minLength: 8)

                    Label(Localization.string("gridEditor:sync"), systemImage: "arrow.triangle.2.circlepath")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)

                    Button {
                        onReset()
                    } label: {
                        Label(Localization.string("redesign:target.reset"), systemImage: "arrow.counterclockwise")
                    }
                    .buttonStyle(.glass)
                    .disabled(!viewModel.canReset)

                    Button {
                        onDone()
                    } label: {
                        Text(Localization.string("gridEditor:done"))
                            .padding(.horizontal, 6)
                    }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
                }

                VStack(spacing: 14) {
                    VStack(spacing: 6) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(Color.primary.opacity(0.35))
                                .frame(width: 5, height: 5)
                            Capsule()
                                .fill(Color.primary.opacity(0.20))
                                .frame(width: 28, height: 3)
                            Capsule()
                                .fill(Color.primary.opacity(0.14))
                                .frame(width: 18, height: 3)
                            Spacer()
                            HStack(spacing: 5) {
                                ForEach(0..<3, id: \.self) { _ in
                                    Capsule()
                                        .fill(Color.primary.opacity(0.18))
                                        .frame(width: 8, height: 3)
                                }
                            }
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 16)
                        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 6, style: .continuous))

                        EnlargedGridHostRepresentable(grid: grid)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)

                        HStack(spacing: 5) {
                            ForEach(0..<6, id: \.self) { index in
                                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                    .fill(index == 0 ? Color.accentColor.opacity(0.75) : Color.primary.opacity(0.16))
                                    .frame(width: 13, height: 11)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.05), in: Capsule())
                    }

                    HStack(spacing: 14) {
                        Text(Localization.string("redesign:target.hint"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        Spacer()

                        Picker(Localization.string("command:stage.density"), selection: Binding(
                            get: { viewModel.preset },
                            set: { onSelectPreset($0) }
                        )) {
                            ForEach(presets, id: \.self) { item in
                                Text(item.title.replacingOccurrences(of: " × ", with: "×"))
                                    .tag(item)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(maxWidth: 360)
                    }
                }
                .padding(20)
                .modifier(LiquidGlassCardModifier(cornerRadius: 24, reduceTransparency: reduceTransparency))
            }
            .padding(.top, 12)
            .padding(.horizontal, 24)
            .padding(.bottom, 22)
        }
        .containerBackground(
            reduceTransparency
                ? AnyShapeStyle(Color(nsColor: .windowBackgroundColor))
                : AnyShapeStyle(.thinMaterial),
            for: .window
        )
    }
}
