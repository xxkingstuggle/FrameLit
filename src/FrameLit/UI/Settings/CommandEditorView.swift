// CommandEditorView.swift
// FrameLit

import AppKit
import Foundation

final class CommandEditorView: NSView {

    var onChange: ((CommandSpec) -> Void)?
    var onNameChange: ((CommandSpec) -> Void)?

    private var command: CommandSpec
    private let preferences: Preferences

    private let nameField = IntrinsicEditableTextField(labelWithString: "")
    private let axisBadge = NSTextField(labelWithString: "")
    private let gridDimensionBadge = NSTextField(labelWithString: "")
    private var targetResetButton: NSButton?
    private(set) var enlargedEditor: EnlargedGridWindowController?
    private let gridPresetControl = ResolutionSegmentedControl()
    private let selectionSummary = NSTextField(labelWithString: "")

    private let detailsStack = NSStackView()
    private let grid: AreaGridView
    private let shortcutField = ShortcutFieldView()
    private let shortcutToggle = NSSwitch()
    private let menuBarToggle = NSSwitch()

    init(command: CommandSpec, preferences: Preferences) {
        self.command = command
        self.preferences = preferences
        self.grid = AreaGridView(axis: command.axis, command: command)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        build()
        applyCommandState()
    }

    required init?(coder: NSCoder) { nil }

    func update(command: CommandSpec) {
        if command.id != self.command.id || command.isDivider { closeEnlargedEditor() }
        self.command = command
        applyCommandState()
    }

    private func applyCommandState() {
        let displayedName = command.isDivider
            ? Localization.string("command:content:title.divider")
            : command.displayName
        // Do not replace an unchanged string while its field editor is active:
        // doing so can reset the insertion point and interrupt IME composition.
        if nameField.stringValue != displayedName {
            nameField.stringValue = displayedName
            nameField.invalidateIntrinsicContentSize()
        }
        nameField.isEditable = !command.isDivider
        nameField.isSelectable = !command.isDivider
        detailsStack.isHidden = command.isDivider

        let presets = GridPreset.presets(for: command.axis)
        let activePreset = preferences.gridPreset(for: command)
        gridPresetControl.segmentCount = presets.count
        for (index, preset) in presets.enumerated() {
            gridPresetControl.setLabel(preset.title.replacingOccurrences(of: " × ", with: "×"), forSegment: index)
            gridPresetControl.setWidth(42, forSegment: index)
        }
        targetResetButton?.isEnabled = CommandDefaults.bundled(axis: command.axis).contains { $0.id == command.id }
        gridPresetControl.selectedSegment = presets.firstIndex(of: activePreset) ?? 2
        grid.update(axis: command.axis, command: command)
        grid.preset = activePreset
        updateLiveReadout(preview: nil)
        enlargedEditor?.update(command: command, preset: activePreset)

        shortcutToggle.state = (command.keyboardShortcut?.enabled ?? false) ? .on : .off
        shortcutField.cancelRecording()
        shortcutField.shortcut = command.keyboardShortcut?.shortcut
        shortcutField.isEnabled = command.keyboardShortcut?.enabled ?? false
        shortcutField.showError(false)

        menuBarToggle.state = (command.visibleInMenuBar?.enabled ?? true) ? .on : .off
        menuBarToggle.isEnabled = command.visibleInMenuBar?.available ?? true
    }

    private func updateLiveReadout(preview: GridFrame?) {
        let axisTitle = Localization.string("command:list:section.axis.title.\(command.axis.rawValue)")
        selectionSummary.stringValue = axisTitle
        selectionSummary.isHidden = command.isDivider
        if command.isDivider {
            axisBadge.stringValue = axisTitle
            gridDimensionBadge.stringValue = ""
        } else if let frame = preview ?? command.targetArea?.area?.segments.first?.frame {
            axisBadge.stringValue = axisTitle
            selectionSummary.stringValue = "\(axisTitle) · \(GridReadout.sizeText(frame, axis: command.axis))"
            gridDimensionBadge.stringValue = GridReadout.text(for: frame, axis: command.axis)
        } else {
            axisBadge.stringValue = axisTitle
            gridDimensionBadge.stringValue = GridReadout.text(for: nil, axis: command.axis)
        }
    }

    @objc private func presetChanged() {
        let presets = GridPreset.presets(for: command.axis)
        let idx = gridPresetControl.selectedSegment
        guard idx >= 0 && idx < presets.count else { return }
        let selected = presets[idx]
        preferences.setGridPreset(selected, for: command)
        grid.preset = selected
        enlargedEditor?.update(command: command, preset: selected)
    }

    private func build() {
        let container = NSStackView()
        container.orientation = .vertical
        container.alignment = .leading
        container.spacing = 14
        container.translatesAutoresizingMaskIntoConstraints = false
        grid.onChange = { [weak self] updated in
            guard let self else { return }
            self.command = updated
            self.applyCommandState()
            self.onChange?(updated)
        }
        grid.onPreviewChange = { [weak self] preview in
            self?.updateLiveReadout(preview: preview)
            self?.grid.superview?.needsDisplay = true
        }
        grid.onRemoveSegment = { [weak self] index in
            self?.confirmRemoveSegment(at: index)
        }

        // Editable title, axis tag and live selection summary.
        nameField.isBordered = false
        nameField.drawsBackground = false
        nameField.focusRingType = .none
        nameField.font = .systemFont(ofSize: 22, weight: .semibold)
        nameField.textColor = .labelColor
        nameField.usesSingleLineMode = true
        nameField.cell?.isScrollable = true
        nameField.lineBreakMode = .byTruncatingTail
        nameField.identifier = NSUserInterfaceItemIdentifier("command.editor.name")
        nameField.toolTip = Localization.string("command:content:title.textfield.tooltip")
        nameField.target = self
        nameField.action = #selector(nameChanged)
        nameField.delegate = self
        nameField.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        nameField.setContentHuggingPriority(.defaultHigh, for: .horizontal)

        axisBadge.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        axisBadge.textColor = .controlAccentColor
        axisBadge.alignment = .center
        axisBadge.drawsBackground = true
        axisBadge.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.10)
        axisBadge.wantsLayer = true
        axisBadge.layer?.cornerRadius = 4
        axisBadge.layer?.masksToBounds = true
        axisBadge.setContentCompressionResistancePriority(.required, for: .horizontal)

        let headerRow = NSStackView(views: [nameField, axisBadge, NSView()])
        headerRow.orientation = .horizontal
        headerRow.alignment = .firstBaseline
        headerRow.spacing = 10
        headerRow.translatesAutoresizingMaskIntoConstraints = false
        container.addArrangedSubview(headerRow)
        headerRow.widthAnchor.constraint(equalTo: container.widthAnchor).isActive = true
        selectionSummary.font = .systemFont(ofSize: 11.5)
        selectionSummary.textColor = .secondaryLabelColor
        container.setCustomSpacing(4, after: headerRow)
        container.addArrangedSubview(selectionSummary)

        detailsStack.orientation = .vertical
        detailsStack.alignment = .leading
        detailsStack.spacing = 12
        detailsStack.translatesAutoresizingMaskIntoConstraints = false

        let targetAreaCard = makeTargetAreaCard()
        detailsStack.addArrangedSubview(targetAreaCard)
        targetAreaCard.widthAnchor.constraint(equalTo: detailsStack.widthAnchor).isActive = true

        let shortcutRow = makeShortcutCard()


        menuBarToggle.target = self
        menuBarToggle.action = #selector(toggleMenuBar)

        let togglesCard = makeGroupedTogglesCard()
        let controls = NSStackView(views: [shortcutRow, makeHairlineSeparator(), togglesCard])
        controls.orientation = .vertical
        controls.alignment = .leading
        controls.spacing = 0
        for child in controls.arrangedSubviews { child.widthAnchor.constraint(equalTo: controls.widthAnchor).isActive = true }
        detailsStack.addArrangedSubview(controls)
        controls.widthAnchor.constraint(equalTo: detailsStack.widthAnchor).isActive = true

        container.addArrangedSubview(detailsStack)
        detailsStack.widthAnchor.constraint(equalTo: container.widthAnchor).isActive = true

        addSubview(container)
        NSLayoutConstraint.activate([
            container.leadingAnchor.constraint(equalTo: leadingAnchor),
            container.trailingAnchor.constraint(equalTo: trailingAnchor),
            container.topAnchor.constraint(equalTo: topAnchor),
            container.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    // MARK: Cards

    private func makeTargetAreaCard() -> NSView {
        let label = NSTextField(labelWithString: Localization.string("command:content.targetArea.title"))
        label.font = .systemFont(ofSize: 12.5, weight: .semibold)
        label.textColor = .labelColor

        gridDimensionBadge.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        gridDimensionBadge.textColor = .secondaryLabelColor

        gridPresetControl.target = self
        gridPresetControl.action = #selector(presetChanged)
        gridPresetControl.trackingMode = .selectOne
        gridPresetControl.segmentStyle = .roundRect
        gridPresetControl.controlSize = .small
        gridPresetControl.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        gridPresetControl.setAccessibilityLabel(Localization.string("command:content.targetArea.grid.label"))
        let reset = NSButton(image: NSImage(systemSymbolName: "arrow.counterclockwise", accessibilityDescription: nil) ?? NSImage(), target: self, action: #selector(resetTarget))
        targetResetButton = reset
        reset.isBordered = false
        reset.toolTip = Localization.string("redesign:target.reset")
        let hint = NSTextField(labelWithString: Localization.string("redesign:target.hint"))
        hint.font = .systemFont(ofSize: 10)
        hint.textColor = .tertiaryLabelColor
        hint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let enlarge = NSButton(title: Localization.string("gridEditor:expand"), target: self, action: #selector(openEnlargedEditor))
        enlarge.identifier = NSUserInterfaceItemIdentifier("gridEditor.expand")
        enlarge.image = NSImage(systemSymbolName: "arrow.up.left.and.arrow.down.right", accessibilityDescription: nil)
        enlarge.imagePosition = .imageLeading
        enlarge.bezelStyle = .rounded
        enlarge.controlSize = .small
        enlarge.contentTintColor = .controlAccentColor
        let header = NSStackView(views: [label, NSView(), enlarge, reset])
        header.orientation = .horizontal
        header.alignment = .centerY
        let well = DesktopGridWell(grid: grid)
        let readout = NSStackView(views: [gridDimensionBadge, NSView(), gridPresetControl])
        readout.orientation = .horizontal
        readout.alignment = .centerY
        readout.spacing = 6
        gridDimensionBadge.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        gridDimensionBadge.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let stack = NSStackView(views: [header, hint, well, readout])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        stack.translatesAutoresizingMaskIntoConstraints = false
        for child in stack.arrangedSubviews { child.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -28).isActive = true }
        return stack
    }

    @objc func openEnlargedEditor() {
        guard !command.isDivider else { return }
        if let enlargedEditor { enlargedEditor.showWindow(nil); enlargedEditor.window?.makeKeyAndOrderFront(nil); return }
        let controller = EnlargedGridWindowController(command: command, preset: preferences.gridPreset(for: command))
        enlargedEditor = controller
        controller.onChange = { [weak self] updated in
            guard let self, updated.id == self.command.id else { return }
            self.command = updated
            self.applyCommandState()
            self.onChange?(updated)
        }
        controller.onPresetChange = { [weak self] selected in
            guard let self else { return }
            self.preferences.setGridPreset(selected, for: self.command)
            self.applyCommandState()
        }
        controller.onReset = { [weak self] in self?.resetTarget() }
        controller.onRemoveSegment = { [weak self] index in
            self?.confirmRemoveSegment(at: index)
        }
        controller.onClose = { [weak self] in self?.enlargedEditor = nil }
        if let window { controller.followLifetime(of: window) }
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    func closeEnlargedEditor() { enlargedEditor?.close(); enlargedEditor = nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { closeEnlargedEditor() }
    }

    @objc private func resetTarget() {
        guard let original = CommandDefaults.bundled(axis: command.axis).first(where: { $0.id == command.id }) else { return }
        command.targetArea = original.targetArea
        applyCommandState()
        onChange?(command)
    }

    private func confirmRemoveSegment(at index: Int) {
        guard let segments = command.targetArea?.area?.segments,
              segments.indices.contains(index) else { return }

        let remove = { [weak self] in
            guard let self,
                  var segments = self.command.targetArea?.area?.segments,
                  segments.indices.contains(index) else { return }
            segments.remove(at: index)
            var feature = self.command.targetArea ?? CommandFeature()
            feature.area = CommandArea(segments: segments)
            self.command.targetArea = feature
            self.applyCommandState()
            self.onChange?(self.command)
        }
        let skipConfirmation = { [weak self] in
            self?.preferences.hideRemoveSegmentDialog = true
            remove()
        }

        guard !preferences.hideRemoveSegmentDialog else {
            remove()
            return
        }

        ModalSheet.removeSegment(onRemove: remove, onDontAsk: skipConfirmation)
            .present(in: window)
    }

    private func makeGroupedTogglesCard() -> NSView {
        makeToggleRow(symbol: "menubar.rectangle",
                      title: Localization.string("command:content.visibleInMenuBar.title"),
                      toggle: menuBarToggle)
    }

    private func makeToggleRow(symbol: String, title: String, toggle: NSSwitch) -> NSView {
        let iconView = NSImageView()
        if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
            let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            iconView.image = image.withSymbolConfiguration(config) ?? image
        }
        iconView.contentTintColor = .secondaryLabelColor
        iconView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 18),
            iconView.heightAnchor.constraint(equalToConstant: 18),
        ])

        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 13, weight: .regular)
        label.textColor = .labelColor

        let row = NSStackView(views: [iconView, label, NSView(), toggle])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        row.edgeInsets = NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 14)
        row.translatesAutoresizingMaskIntoConstraints = false
        row.heightAnchor.constraint(equalToConstant: 42).isActive = true
        return row
    }

    private func makeHairlineSeparator() -> NSView {
        let box = NSBox()
        box.boxType = .separator
        box.translatesAutoresizingMaskIntoConstraints = false
        return box
    }

    private func makeShortcutCard() -> NSView {
        let iconView = NSImageView()
        if let image = NSImage(systemSymbolName: "command", accessibilityDescription: nil) {
            let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            iconView.image = image.withSymbolConfiguration(config) ?? image
        }
        iconView.contentTintColor = .secondaryLabelColor
        iconView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 18),
            iconView.heightAnchor.constraint(equalToConstant: 18),
        ])

        let title = NSTextField(labelWithString: Localization.string("command:content.keyboardShortcut.title"))
        title.font = .systemFont(ofSize: 13, weight: .medium)
        title.textColor = .labelColor

        shortcutToggle.target = self
        shortcutToggle.action = #selector(toggleShortcut)

        let header = NSStackView(views: [iconView, title, NSView(), shortcutToggle])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 8

        shortcutField.onChange = { [weak self] spec in
            self?.applyShortcut(spec)
        }

        let stack = NSStackView(views: [header, shortcutField])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let card = stack
        header.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -28).isActive = true
        shortcutField.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -28).isActive = true
        return card
    }

    // MARK: Actions

    @objc private func nameChanged() {
        commitName()
    }

    private func commitName() {
        guard !command.isDivider,
              nameField.stringValue != command.displayName else { return }
        // Built-in rows may also be renamed; saving literal text intentionally
        // replaces the original localisation key, matching the editor action.
        command.name = nameField.stringValue
        onNameChange?(command)
    }

    @objc private func toggleShortcut() {
        var feature = command.keyboardShortcut ?? CommandShortcutFeature()
        feature.enabled = shortcutToggle.state == .on
        command.keyboardShortcut = feature
        shortcutField.showError(false)
        shortcutField.shortcut = feature.shortcut
        shortcutField.isEnabled = feature.enabled
        if feature.enabled && feature.shortcut == nil {
            shortcutField.beginRecording()
        }
        onChange?(command)
    }

    private func applyShortcut(_ spec: KeyboardShortcutSpec?) {
        // "shortcuts:field.title.error.taken" — the shipping editor refuses a
        // combination another command already owns.
        if let spec, !shortcutField.allowDuplicates,
           shortCutIsTaken(spec) {
            shortcutField.shortcut = command.keyboardShortcut?.shortcut
            shortcutField.showError(true)
            return
        }
        shortcutField.showError(false)

        var feature = command.keyboardShortcut ?? CommandShortcutFeature()
        feature.shortcut = spec
        feature.enabled = spec != nil
        command.keyboardShortcut = feature
        shortcutToggle.state = feature.enabled ? .on : .off
        shortcutField.shortcut = spec
        shortcutField.isEnabled = feature.enabled
        onChange?(command)
    }

    private func shortCutIsTaken(_ spec: KeyboardShortcutSpec) -> Bool {
        let all = command.axis == .horizontal
            ? preferences.horizontalCommands
            : preferences.verticalCommands
        return all.contains { other in
            other.id != command.id
                && other.keyboardShortcut?.enabled == true
                && other.keyboardShortcut?.shortcut == spec
        }
    }

    @objc private func toggleMenuBar() {
        var feature = command.visibleInMenuBar ?? CommandFeature()
        feature.enabled = menuBarToggle.state == .on
        command.visibleInMenuBar = feature
        onChange?(command)
    }
}

extension CommandEditorView: NSTextFieldDelegate {
    func controlTextDidChange(_ notification: Notification) {
        guard notification.object as? NSTextField === nameField,
              (nameField.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
        commitName()
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard notification.object as? NSTextField === nameField else { return }
        commitName()
    }
}

/// Editable single-line `NSTextField` that reports its text width as its intrinsic
/// width so it never collapses next to a trailing spacer inside an `NSStackView`.
private final class IntrinsicEditableTextField: NSTextField {
    override var intrinsicContentSize: NSSize {
        var size = super.intrinsicContentSize
        if size.width == NSView.noIntrinsicMetric, let cell {
            let measured = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: 10_000, height: 10_000))
            size.width = max(44, ceil(measured.width) + 6)
        }
        return size
    }

    override func textDidChange(_ notification: Notification) {
        super.textDidChange(notification)
        invalidateIntrinsicContentSize()
    }
}

// MARK: - Grid

/// The "Intended window size and position" grid.
///
/// Draws the command's target segments as distinct micro-rounded tiles on a neutral background.
/// Unselected tiles are white; selected tiles use the system accent color.
/// Supports interior move preserving size, edge/corner resize, empty canvas rectangle drawing,
/// coarse snap presets with truthful partial-tile rendering for non-aligned frames, and escape to cancel.
final class AreaGridView: NSView {
    private static let canvasCornerRadius: CGFloat = 10


    private var axis: CommandAxis
    private var command: CommandSpec
    var preset: GridPreset {
        didSet {
            if oldValue != preset {
                cachedGeometry = nil
                superview?.needsDisplay = true
                needsDisplay = true
                window?.invalidateCursorRects(for: self)
            }
        }
    }
    private(set) var previewSelectionFrame: GridFrame?
    var onChange: ((CommandSpec) -> Void)?
    var onPreviewChange: ((GridFrame?) -> Void)?
    var displayFractions: Bool = false

    private var cachedGeometry: GridEditorGeometry?
    private var isDarkAppearance = false

    static let minMoveDistance: CGFloat = 1.0
    static let pointBrightness: CGFloat = 1.0

    static func fractionLabel(_ numerator: Int, _ denominator: Int) -> String {
        GridReadout.fractionLabel(numerator, denominator)
    }

    var onRemoveSegment: ((Int) -> Void)?

    private enum Gesture {
        case move(initialFrame: GridFrame, startPoint: CGPoint, segmentIndex: Int)
        case resize(initialFrame: GridFrame, handle: GridHandle, startPoint: CGPoint, segmentIndex: Int)
        case draw(startPoint: CGPoint, startTile: (col: Int, row: Int))
    }
    private var activeGesture: Gesture?
    private var hasDragged = false

    init(axis: CommandAxis, command: CommandSpec) {
        self.axis = axis
        self.command = command
        self.preset = GridPreset.finest(for: axis)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        self.isDarkAppearance = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        isDarkAppearance = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        needsDisplay = true
    }

    func update(command: CommandSpec) {
        update(axis: command.axis, command: command)
    }

    func update(axis: CommandAxis, command: CommandSpec) {
        let axisChanged = (self.axis != axis)
        self.axis = axis
        self.command = command
        if axisChanged {
            self.preset = GridPreset.finest(for: axis)
            self.cachedGeometry = nil
        }
        cancelActiveGesture()
        superview?.needsDisplay = true
        needsDisplay = true
    }

    override var isFlipped: Bool { true }

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        guard let segments = command.targetArea?.area?.segments,
              let index = segments.indices.first(where: { geometry.rect(for: segments[$0].frame).contains(point) }) else {
            return super.menu(for: event)
        }

        let menu = NSMenu()
        let remove = NSMenuItem(title: Localization.string("area:grid:segment.remove.tooltip"),
                                action: #selector(removeSegmentFromMenu(_:)), keyEquivalent: "")
        remove.target = self
        remove.representedObject = index
        menu.addItem(remove)
        return menu
    }

    @objc private func removeSegmentFromMenu(_ sender: NSMenuItem) {
        guard let index = sender.representedObject as? Int else { return }
        onRemoveSegment?(index)
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 160)
    }

    private var geometry: GridEditorGeometry {
        if let cached = cachedGeometry, cached.size == bounds.size, cached.preset == preset {
            return cached
        }
        let g = GridEditorGeometry(size: bounds.size, preset: preset)
        cachedGeometry = g
        return g
    }

    var displayFrames: [GridFrame] {
        let result: [GridFrame]
        if let preview = previewSelectionFrame {
            if case .move(_, _, let segIdx) = activeGesture,
               let segments = command.targetArea?.area?.segments, segIdx < segments.count {
                var frames = segments.map(\.frame)
                frames[segIdx] = preview
                result = frames
            } else if case .resize(_, _, _, let segIdx) = activeGesture,
                      let segments = command.targetArea?.area?.segments, segIdx < segments.count {
                var frames = segments.map(\.frame)
                frames[segIdx] = preview
                result = frames
            } else {
                result = [preview]
            }
        } else {
            result = (command.targetArea?.area?.segments ?? []).map(\.frame)
        }

        return result
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let isDark = isDarkAppearance
        let geom = geometry
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency

        // Translucent adaptive neutral canvas background
        let canvasPath = CGPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                                cornerWidth: Self.canvasCornerRadius,
                                cornerHeight: Self.canvasCornerRadius, transform: nil)
        ctx.saveGState()
        ctx.addPath(canvasPath)
        ctx.clip()
        ctx.setFillColor(SettingsDesign.gridCanvasBackground(
            isDark: isDark,
            reduceTransparency: reduceTransparency
        ).cgColor)
        ctx.fill(bounds)
        ctx.restoreGState()

        // Outer screen bezel stroke
        ctx.setStrokeColor((isDark ? NSColor.white : NSColor.black)
            .withAlphaComponent(highContrast ? 0.30 : (isDark ? 0.12 : 0.09)).cgColor)
        ctx.setLineWidth(0.75)
        ctx.addPath(canvasPath)
        ctx.strokePath()

        let activeFrames = displayFrames

        var accent: NSColor = .controlAccentColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            accent = NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? .controlAccentColor
        }
        let isDense = true
        let majorAlpha: CGFloat = highContrast ? 0.52 : (isDark ? 0.16 : 0.13)
        let minorAlpha: CGFloat = highContrast ? 0.26 : (isDark ? 0.065 : 0.055)
        let majorStride = 6

        if isDense {
            ctx.setStrokeColor((isDark ? NSColor.white : NSColor.black).withAlphaComponent(minorAlpha).cgColor)
            ctx.setLineWidth(highContrast ? 0.75 : 0.5)
            for col in 1..<geom.preset.columns where col % majorStride != 0 {
                let x = geom.content.minX + geom.content.width * CGFloat(col) / CGFloat(geom.preset.columns)
                ctx.move(to: CGPoint(x: x, y: geom.content.minY))
                ctx.addLine(to: CGPoint(x: x, y: geom.content.maxY))
            }
            for row in 1..<geom.preset.rows where row % majorStride != 0 {
                let y = geom.content.minY + geom.content.height * CGFloat(row) / CGFloat(geom.preset.rows)
                ctx.move(to: CGPoint(x: geom.content.minX, y: y))
                ctx.addLine(to: CGPoint(x: geom.content.maxX, y: y))
            }
            ctx.strokePath()
        }

        ctx.setLineDash(phase: 0, lengths: [2, 3])
        ctx.setStrokeColor((isDark ? NSColor.white : NSColor.black).withAlphaComponent(majorAlpha).cgColor)
        ctx.setLineWidth(highContrast ? 1 : 0.5)
        for col in 1..<geom.preset.columns where !isDense || col % majorStride == 0 {
            let x = geom.content.minX + geom.content.width * CGFloat(col) / CGFloat(geom.preset.columns)
            ctx.move(to: CGPoint(x: x, y: geom.content.minY))
            ctx.addLine(to: CGPoint(x: x, y: geom.content.maxY))
        }
        for row in 1..<geom.preset.rows where !isDense || row % majorStride == 0 {
            let y = geom.content.minY + geom.content.height * CGFloat(row) / CGFloat(geom.preset.rows)
            ctx.move(to: CGPoint(x: geom.content.minX, y: y))
            ctx.addLine(to: CGPoint(x: geom.content.maxX, y: y))
        }
        ctx.strokePath()

        ctx.setLineDash(phase: 0, lengths: [])
        // Translucent controlAccentColor glass target region
        for frame in activeFrames {
            let rect = geom.rect(for: frame)
            let cornerRadius = min(Self.canvasCornerRadius, rect.width / 2, rect.height / 2)
            let selectionPath = CGPath(roundedRect: rect,
                                       cornerWidth: cornerRadius,
                                       cornerHeight: cornerRadius,
                                       transform: nil)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: 2),
                          blur: 10,
                          color: accent.withAlphaComponent(isDark ? 0.24 : 0.15).cgColor)
            let baseAlpha: CGFloat = reduceTransparency ? (isDark ? 0.36 : 0.28) : (isDark ? 0.24 : 0.18)
            ctx.setFillColor(accent.withAlphaComponent(baseAlpha).cgColor)
            ctx.addPath(selectionPath)
            ctx.fillPath()
            ctx.restoreGState()
            ctx.setStrokeColor(accent.withAlphaComponent(highContrast ? 1.0 : 0.88).cgColor)
            let outlineWidth: CGFloat = highContrast ? 2.25 : 1.5
            let outlineInset = outlineWidth / 2
            let outlineRect = rect.insetBy(dx: outlineInset, dy: outlineInset)
            let outlineRadius = max(0, cornerRadius - outlineInset)
            let outlinePath = CGPath(roundedRect: outlineRect,
                                     cornerWidth: outlineRadius,
                                     cornerHeight: outlineRadius,
                                     transform: nil)
            ctx.setLineWidth(outlineWidth)
            ctx.addPath(outlinePath)
            ctx.strokePath()
            ctx.saveGState()
            ctx.addPath(selectionPath)
            ctx.clip()
            // Top glass specular sheen
            if !reduceTransparency, rect.height >= 24 {
                let sheenHeight = min(20, rect.height * 0.28)
                let sheenRect = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: sheenHeight)
                if let sheen = NSGradient(starting: NSColor.white.withAlphaComponent(isDark ? 0.08 : 0.16),
                                          ending: NSColor.white.withAlphaComponent(0.0)) {
                    sheen.draw(in: sheenRect, angle: 90)
                }
            }
            // Visible corner and edge handles correspond to the real resize hit targets.
            for point in [CGPoint(x: rect.minX + 5, y: rect.minY + 5),
                          CGPoint(x: rect.maxX - 5, y: rect.minY + 5),
                          CGPoint(x: rect.minX + 5, y: rect.maxY - 5),
                          CGPoint(x: rect.maxX - 5, y: rect.maxY - 5)] where rect.width >= 16 && rect.height >= 16 {
                ctx.setFillColor((isDark ? NSColor.white.withAlphaComponent(0.92) : NSColor.white).cgColor)
                ctx.setStrokeColor(accent.cgColor)
                ctx.setLineWidth(1.25)
                let handle = CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6)
                ctx.fillEllipse(in: handle)
                ctx.strokeEllipse(in: handle)
            }
            ctx.setFillColor(accent.cgColor)
            for y in [rect.minY + 2.5, rect.maxY - 4] where rect.width >= 28 {
                let pill = CGPath(roundedRect: CGRect(x: rect.midX - 6, y: y, width: 12, height: 1.5),
                                  cornerWidth: 0.75, cornerHeight: 0.75, transform: nil)
                ctx.addPath(pill)
                ctx.fillPath()
            }
            for x in [rect.minX + 2.5, rect.maxX - 4] where rect.height >= 28 {
                let pill = CGPath(roundedRect: CGRect(x: x, y: rect.midY - 6, width: 1.5, height: 12),
                                  cornerWidth: 0.75, cornerHeight: 0.75, transform: nil)
                ctx.addPath(pill)
                ctx.fillPath()
            }
            if rect.width > 90 && rect.height > 65 {
                let text = String(format: "%.0f%% × %.0f%%", rect.width / geom.content.width * 100, rect.height / geom.content.height * 100) as NSString
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
                    .foregroundColor: isDark ? NSColor.white : NSColor.labelColor,
                ]
                let size = text.size(withAttributes: attrs)
                let hud = NSRect(x: rect.midX - size.width / 2 - 11,
                                 y: rect.midY - 11,
                                 width: size.width + 22,
                                 height: 22)
                let hudPath = NSBezierPath(roundedRect: hud, xRadius: 11, yRadius: 11)
                let pillFill = isDark
                    ? NSColor.black.withAlphaComponent(reduceTransparency ? 0.82 : 0.46)
                    : NSColor.white.withAlphaComponent(reduceTransparency ? 0.96 : 0.86)
                pillFill.setFill()
                hudPath.fill()
                accent.withAlphaComponent(isDark ? 0.48 : 0.34).setStroke()
                hudPath.lineWidth = 0.75
                hudPath.stroke()
                text.draw(at: NSPoint(x: hud.minX + 11, y: hud.minY + (hud.height - size.height) / 2), withAttributes: attrs)
            }
            ctx.restoreGState()
            // The corner resize handles are clipped by the same frame radius,
            // then the shared rounded outline is restored on top of them.
            ctx.setStrokeColor(accent.withAlphaComponent(highContrast ? 1.0 : 0.88).cgColor)
            ctx.setLineWidth(outlineWidth)
            ctx.addPath(outlinePath)
            ctx.strokePath()
        }
    }

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            cancelActiveGesture()
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        cancelActiveGesture()
    }

    func cancelActiveGesture() {
        if activeGesture != nil || previewSelectionFrame != nil || hasDragged {
            activeGesture = nil
            previewSelectionFrame = nil
            hasDragged = false
            onPreviewChange?(nil)
            window?.invalidateCursorRects(for: self)
            needsDisplay = true
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        hasDragged = false
        let point = convert(event.locationInWindow, from: nil)
        let geom = geometry
        let segments = command.targetArea?.area?.segments ?? []

        var hitIdx: Int? = nil
        var hitHandle: GridHandle? = nil

        for (index, seg) in segments.enumerated() {
            let rect = geom.rect(for: seg.frame)
            if let h = GridEditing.handle(at: point, in: rect) {
                hitIdx = index
                hitHandle = h
                break
            }
        }

        if let index = hitIdx, let handle = hitHandle {
            let initial = segments[index].frame
            if handle.isMove {
                activeGesture = .move(initialFrame: initial, startPoint: point, segmentIndex: index)
            } else {
                activeGesture = .resize(initialFrame: initial, handle: handle, startPoint: point, segmentIndex: index)
            }
            needsDisplay = true
        } else {
            let canonical = geom.editingPoint(point)
            let tile = GridEditing.tile(at: canonical, preset: preset)
            activeGesture = .draw(startPoint: point, startTile: tile)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let gesture = activeGesture else { return }
        let point = convert(event.locationInWindow, from: nil)
        let geom = geometry
        let canonical = geom.editingPoint(point)

        var newFrame: GridFrame? = nil

        switch gesture {
        case .move(let initialFrame, let startPoint, _):
            let dist = hypot(point.x - startPoint.x, point.y - startPoint.y)
            if dist >= Self.minMoveDistance {
                hasDragged = true
            }
            guard hasDragged else { return }
            let startCanonical = geom.editingPoint(startPoint)
            let delta = CGPoint(x: canonical.x - startCanonical.x, y: canonical.y - startCanonical.y)
            newFrame = GridEditing.moved(initialFrame, byCanonical: delta, preset: preset)

        case .resize(let initialFrame, let handle, let startPoint, _):
            let dist = hypot(point.x - startPoint.x, point.y - startPoint.y)
            if dist >= Self.minMoveDistance {
                hasDragged = true
            }
            guard hasDragged else { return }
            newFrame = GridEditing.resized(initialFrame, handle: handle, to: canonical, preset: preset)

        case .draw(let startPoint, let startTile):
            let dist = hypot(point.x - startPoint.x, point.y - startPoint.y)
            let currentTile = GridEditing.tile(at: canonical, preset: preset)
            if dist >= 4 || currentTile.col != startTile.col || currentTile.row != startTile.row {
                hasDragged = true
                newFrame = GridEditing.drawn(from: startTile, to: currentTile, preset: preset)
            }
        }

        if let f = newFrame, f != previewSelectionFrame {
            previewSelectionFrame = f
            onPreviewChange?(f)
            needsDisplay = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            activeGesture = nil
            previewSelectionFrame = nil
            hasDragged = false
            onPreviewChange?(nil)
            window?.invalidateCursorRects(for: self)
            needsDisplay = true
        }
        guard hasDragged, let gesture = activeGesture else { return }

        switch gesture {
        case .move(let initialFrame, _, let segmentIndex):
            if let finalFrame = previewSelectionFrame, finalFrame != initialFrame {
                commitSegmentFrame(finalFrame, at: segmentIndex)
            }

        case .resize(let initialFrame, _, _, let segmentIndex):
            if let finalFrame = previewSelectionFrame, finalFrame != initialFrame {
                commitSegmentFrame(finalFrame, at: segmentIndex)
            }

        case .draw:
            if let preview = previewSelectionFrame {
                commitNewDrawnFrame(preview)
            }
        }
    }

    private func commitSegmentFrame(_ frame: GridFrame, at index: Int) {
        var segments = command.targetArea?.area?.segments ?? []
        guard index < segments.count else { return }
        segments[index].frame = frame
        var feature = command.targetArea ?? CommandFeature()
        feature.area = CommandArea(segments: segments)
        command.targetArea = feature
        onChange?(command)
    }

    private func commitNewDrawnFrame(_ frame: GridFrame) {
        var segments = command.targetArea?.area?.segments ?? []
        // A draw gesture starts only outside every existing target segment.
        // Keep each existing area and put the new one first so the editor's
        // primary readout and older first-segment consumers track the latest draw.
        segments.insert(AreaSegment(frame: frame), at: 0)
        var feature = command.targetArea ?? CommandFeature()
        feature.area = CommandArea(segments: segments)
        command.targetArea = feature
        onChange?(command)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .crosshair)

        guard let segments = command.targetArea?.area?.segments,
              let first = segments.first else { return }
        let geom = geometry
        let rect = geom.rect(for: first.frame)
        guard rect.width > 0, rect.height > 0 else { return }

        let bx = min(8, rect.width / 3)
        let by = min(8, rect.height / 3)

        // Center: move cursor
        let centerRect = rect.insetBy(dx: bx, dy: by)
        if centerRect.width > 0 && centerRect.height > 0 {
            addCursorRect(centerRect, cursor: .openHand)
        }

        // Left / Right edges
        let leftRect = CGRect(x: rect.minX - 4, y: rect.minY + by, width: bx + 4, height: max(1, rect.height - 2 * by))
        let rightRect = CGRect(x: rect.maxX - bx, y: rect.minY + by, width: bx + 4, height: max(1, rect.height - 2 * by))
        addCursorRect(leftRect, cursor: .resizeLeftRight)
        addCursorRect(rightRect, cursor: .resizeLeftRight)

        // Top / Bottom edges
        let topRect = CGRect(x: rect.minX + bx, y: rect.minY - 4, width: max(1, rect.width - 2 * bx), height: by + 4)
        let bottomRect = CGRect(x: rect.minX + bx, y: rect.maxY - by, width: max(1, rect.width - 2 * bx), height: by + 4)
        addCursorRect(topRect, cursor: .resizeUpDown)
        addCursorRect(bottomRect, cursor: .resizeUpDown)

        // Corners
        let tl = CGRect(x: rect.minX - 4, y: rect.minY - 4, width: bx + 4, height: by + 4)
        let tr = CGRect(x: rect.maxX - bx, y: rect.minY - 4, width: bx + 4, height: by + 4)
        let bl = CGRect(x: rect.minX - 4, y: rect.maxY - by, width: bx + 4, height: by + 4)
        let br = CGRect(x: rect.maxX - bx, y: rect.maxY - by, width: bx + 4, height: by + 4)
        for corner in [tl, tr, bl, br] {
            addCursorRect(corner, cursor: .crosshair)
        }
    }
}

// MARK: - Shortcut field

/// Records a keyboard shortcut combination.
final class ShortcutFieldView: NSView {

    var onChange: ((KeyboardShortcutSpec?) -> Void)?
    var shortcut: KeyboardShortcutSpec? {
        didSet { updateText() }
    }
    var isEnabled: Bool = true {
        didSet {
            if !isEnabled, isRecording {
                isRecording = false
            }
            updateText()
            needsDisplay = true
        }
    }

    /// Set by the editor when it wants to permit a duplicate combination.
    var allowDuplicates = false

    private var showsError = false

    /// Show "This combination is taken" in place of the shortcut text.
    func showError(_ value: Bool) {
        showsError = value
        updateText()
        needsDisplay = true
    }

    private let label = NSTextField(labelWithString: "")
    private let clearButton = NSButton()
    private(set) var isRecording = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        build()
    }

    required init?(coder: NSCoder) { nil }

    private func build() {
        wantsLayer = true

        label.alignment = .center
        label.font = .monospacedSystemFont(ofSize: 12.5, weight: .medium)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        clearButton.image = NSImage(systemSymbolName: "xmark.circle.fill",
                                    accessibilityDescription: Localization.string("shortcuts:field.button.clear.tooltip"))
        clearButton.isBordered = false
        clearButton.contentTintColor = .secondaryLabelColor
        clearButton.toolTip = Localization.string("shortcuts:field.button.clear.tooltip")
        clearButton.identifier = NSUserInterfaceItemIdentifier("shortcut.clear")
        clearButton.target = self
        clearButton.action = #selector(clearShortcut)
        clearButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(clearButton)

        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 10),
            label.trailingAnchor.constraint(lessThanOrEqualTo: clearButton.leadingAnchor, constant: -4),
            clearButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            clearButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            clearButton.widthAnchor.constraint(equalToConstant: 18),
            clearButton.heightAnchor.constraint(equalToConstant: 18),
            heightAnchor.constraint(equalToConstant: 32),
        ])
        updateText()
    }

    override var wantsUpdateLayer: Bool { false }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateLayer()
        needsDisplay = true
    }

    func beginRecording() {
        guard isEnabled else { return }
        showsError = false
        guard let window else {
            updateText()
            return
        }
        _ = window.makeFirstResponder(self)
        isRecording = true
        updateText()
    }

    func cancelRecording() {
        guard isRecording else { return }
        isRecording = false
        updateText()
    }

    @objc func clearShortcut() {
        guard isEnabled else { return }
        showsError = false
        isRecording = false
        shortcut = nil
        onChange?(nil)
    }

    override func updateLayer() {
        guard let layer else { return }
        label.isHidden = shortcut != nil && !isRecording && !showsError
        clearButton.isHidden = !(isEnabled && shortcut != nil && !isRecording && !showsError)
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        layer.cornerRadius = 7
        if showsError {
            layer.borderWidth = 1.0
            layer.backgroundColor = NSColor.systemRed.withAlphaComponent(0.10).cgColor
            layer.borderColor = NSColor.systemRed.withAlphaComponent(0.65).cgColor
        } else if isRecording {
            layer.borderWidth = 1.5
            layer.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.16 : 0.10).cgColor
            layer.borderColor = NSColor.controlAccentColor.cgColor
        } else if shortcut == nil {
            let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            layer.borderWidth = isEnabled ? (highContrast ? 1.0 : 0.75) : 0.5
            layer.backgroundColor = (isEnabled ? SettingsDesign.well : SettingsDesign.well.withAlphaComponent(0.55)).cgColor
            let borderAlpha: CGFloat = isEnabled ? (highContrast ? 0.8 : (isDark ? 0.55 : 0.65)) : 0.28
            layer.borderColor = NSColor.separatorColor.withAlphaComponent(borderAlpha).cgColor
        } else {
            layer.backgroundColor = NSColor.clear.cgColor
            layer.borderColor = nil
            layer.borderWidth = 0
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        updateLayer()
        guard let shortcut, !isRecording, !showsError else { return }
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let tokens = Self.keyCapTokens(for: shortcut)
        let layout = Self.keyCapLayout(
            for: shortcut,
            in: bounds,
            showsClearButton: !clearButton.isHidden,
            clearButtonMinX: clearButton.frame.width > 0 ? clearButton.frame.minX : nil)
        let font = NSFont.monospacedSystemFont(ofSize: layout.fontSize, weight: .semibold)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: isEnabled ? NSColor.labelColor : .tertiaryLabelColor
        ]
        for (token, key) in zip(tokens, layout.frames) {
            let text = token as NSString
            let size = text.size(withAttributes: attrs)
            let outer = key.insetBy(dx: 0.5, dy: 0.5)
            let facePath = NSBezierPath(roundedRect: outer, xRadius: 7, yRadius: 7)
            (isDark ? NSColor.white.withAlphaComponent(0.11)
                    : NSColor.white.withAlphaComponent(0.92)).setFill()
            facePath.fill()

            (isDark ? NSColor.white : NSColor.black)
                .withAlphaComponent(highContrast ? 0.55 : (isDark ? 0.18 : 0.14))
                .setStroke()
            facePath.lineWidth = highContrast ? 1.0 : 0.75
            facePath.stroke()

            text.draw(at: NSPoint(x: outer.midX - size.width / 2, y: outer.midY - size.height / 2), withAttributes: attrs)
        }
    }

    private func updateText() {
        clearButton.isHidden = !(isEnabled && shortcut != nil && !isRecording && !showsError)
        if showsError {
            label.stringValue = Localization.string("shortcuts:field.title.error.taken")
            label.textColor = .systemRed
            needsDisplay = true
            return
        }
        if isRecording {
            label.stringValue = Localization.string("shortcuts:field.title.edit")
            label.textColor = .controlAccentColor
        } else if let shortcut {
            label.stringValue = Self.describe(shortcut)
            label.textColor = isEnabled ? .labelColor : .tertiaryLabelColor
        } else {
            label.stringValue = Localization.string("shortcuts:field.title.view")
            label.textColor = isEnabled ? .secondaryLabelColor : .tertiaryLabelColor
        }
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        showsError = false
        window?.makeFirstResponder(self)
        isRecording = true
        updateText()
    }

    override var acceptsFirstResponder: Bool { isEnabled }

    override func resignFirstResponder() -> Bool {
        if isRecording {
            isRecording = false
            updateText()
        }
        return super.resignFirstResponder()
    }

    override func keyDown(with event: NSEvent) {
        guard isRecording else { return super.keyDown(with: event) }

        if event.keyCode == 53 { // escape cancels
            isRecording = false
            updateText()
            return
        }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let carbon = CarbonModifiers.from(flags: flags)
        if carbon == 0 && (event.keyCode == 51 || event.keyCode == 117) {
            clearShortcut()
            return
        }
        guard carbon != 0 else { return }

        let spec = KeyboardShortcutSpec(carbonKeyCode: Int(event.keyCode),
                                        carbonModifiers: carbon)
        isRecording = false
        if let onChange {
            onChange(spec)
        } else {
            shortcut = spec
        }
    }

    struct KeyCapLayout {
        let frames: [NSRect]
        let fontSize: CGFloat
    }

    /// Computes non-overlapping keycap rects for all tokens without ever dropping
    /// the trailing primary keycap, compressing padding/spacing when narrow.
    static func keyCapLayout(for shortcut: KeyboardShortcutSpec,
                             in bounds: NSRect,
                             showsClearButton: Bool,
                             clearButtonMinX: CGFloat?) -> KeyCapLayout {
        let tokens = keyCapTokens(for: shortcut)
        guard !tokens.isEmpty, bounds.width > 0 else {
            return KeyCapLayout(frames: [], fontSize: 13)
        }
        let leadingInset: CGFloat = 6
        let reservedTrailing: CGFloat
        if !showsClearButton {
            reservedTrailing = 6
        } else if let clearButtonMinX, clearButtonMinX > 0 {
            reservedTrailing = max(28, bounds.width - clearButtonMinX + 6)
        } else {
            reservedTrailing = 28
        }
        let availableWidth = max(1, bounds.width - leadingInset - reservedTrailing)
        let capHeight: CGFloat = 27
        let capY = floor((bounds.height - capHeight) / 2)

        struct Candidate {
            let fontSize: CGFloat
            let padding: CGFloat
            let minWidth: CGFloat
            let spacing: CGFloat
        }
        let candidates: [Candidate] = [
            Candidate(fontSize: 13, padding: 14, minWidth: 27, spacing: 6),
            Candidate(fontSize: 12.5, padding: 10, minWidth: 22, spacing: 4),
            Candidate(fontSize: 11.5, padding: 8, minWidth: 18, spacing: 3),
        ]

        var chosenFontSize: CGFloat = 11.5
        var chosenSpacing: CGFloat = 3
        var widths: [CGFloat] = []

        for candidate in candidates {
            let font = NSFont.systemFont(ofSize: candidate.fontSize, weight: .medium)
            let attrs: [NSAttributedString.Key: Any] = [.font: font]
            let measured = tokens.map { token -> CGFloat in
                let textWidth = (token as NSString).size(withAttributes: attrs).width
                return max(candidate.minWidth, ceil(textWidth) + candidate.padding)
            }
            let total = measured.reduce(0, +) + candidate.spacing * CGFloat(max(0, tokens.count - 1))
            chosenFontSize = candidate.fontSize
            chosenSpacing = candidate.spacing
            widths = measured
            if total <= availableWidth {
                break
            }
        }

        let gapCount = CGFloat(max(0, tokens.count - 1))
        let contentTotal = widths.reduce(0, +)
        if contentTotal + chosenSpacing * gapCount > availableWidth {
            let effectiveSpacing: CGFloat = gapCount > 0
                ? min(chosenSpacing, max(1, (availableWidth * 0.12) / gapCount))
                : 0
            let targetContent = max(1, availableWidth - effectiveSpacing * gapCount)
            let scale = targetContent / max(1, contentTotal)
            chosenSpacing = effectiveSpacing
            widths = widths.map { max(10, $0 * scale) }
        }

        var x = leadingInset
        var frames: [NSRect] = []
        for width in widths {
            frames.append(NSRect(x: x, y: capY, width: width, height: capHeight))
            x += width + chosenSpacing
        }
        return KeyCapLayout(frames: frames, fontSize: chosenFontSize)
    }

    /// Modifier symbols followed by the keycap label, kept as separate tokens
    /// so multi-character keys (e.g. `F12`, `Num 1`) render inside a single cap.
    static func keyCapTokens(for shortcut: KeyboardShortcutSpec) -> [String] {
        var tokens = CarbonModifiers.glyphs(shortcut.carbonModifiers).map { String($0) }
        tokens.append(keyLabel(for: shortcut.carbonKeyCode))
        return tokens
    }

    /// Human-readable label for a Carbon virtual key code.
    static func keyLabel(for carbonKeyCode: Int) -> String {
        switch carbonKeyCode {
        case 123: return "←"
        case 124: return "→"
        case 125: return "↓"
        case 126: return "↑"
        case 36:  return "↩"
        case 48:  return "⇥"
        case 49:  return "␣"
        case 51:  return "⌫"
        case 53:  return "⎋"
        case 71:  return "⌧"
        case 76:  return "⌤"
        case 114: return "Help"
        case 115: return "↖"
        case 116: return "⇞"
        case 117: return "⌦"
        case 119: return "↘"
        case 121: return "⇟"
        default:
            let map: [Int: String] = [
                0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X",
                8: "C", 9: "V", 10: "§", 11: "B", 12: "Q", 13: "W", 14: "E", 15: "R",
                16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6",
                23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0",
                30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 37: "L",
                38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/",
                45: "N", 46: "M", 47: ".", 50: "`",
                64: "F17", 65: "Num .", 67: "Num *", 69: "Num +", 75: "Num /",
                78: "Num -", 79: "F18", 80: "F19", 81: "Num =", 82: "Num 0",
                83: "Num 1", 84: "Num 2", 85: "Num 3", 86: "Num 4", 87: "Num 5",
                88: "Num 6", 89: "Num 7", 90: "F20", 91: "Num 8", 92: "Num 9",
                96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8", 101: "F9",
                103: "F11", 105: "F13", 106: "F16", 107: "F14", 109: "F10",
                111: "F12", 113: "F15", 118: "F4", 120: "F2", 122: "F1",
            ]
            return map[carbonKeyCode] ?? "#\(carbonKeyCode)"
        }
    }

    /// Render like the system: modifier glyphs then the key.
    static func describe(_ shortcut: KeyboardShortcutSpec) -> String {
        keyCapTokens(for: shortcut).joined()
    }
}
