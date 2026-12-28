// CommandListSectionView.swift
// FrameLit

import AppKit
import Foundation

final class CommandListSectionView: NSView {

    var onSelect: ((CommandSpec) -> Void)?
    var onDelete: ((CommandSpec) -> Void)?
    var onMove: ((CommandSpec, Int) -> Void)?
    var onReorder: ((CommandSpec, Int) -> Void)?
    var onAdd: ((SettingsContentViewController.NewItemKind) -> Void)?
    var onCommandChange: ((CommandSpec) -> Void)?

    private let axis: CommandAxis
    private var commands: [CommandSpec]
    private let preferences: Preferences
    private var filterQuery = ""

    private var isExpanded: Bool
    private let rowsStack = NSStackView()
    private var rowViews: [CommandRowView] = []
    private weak var dropTargetRow: CommandRowView?
    private var activeDrag: CommandRowDragSession?
    private var expandButton: NSButton?
    private var countLabel: NSTextField?
    var selectedCommandID: UUID? {
        didSet { updateSelection() }
    }

    init(axis: CommandAxis, commands: [CommandSpec], preferences: Preferences,
         selectedCommandID: UUID? = nil) {
        self.axis = axis
        self.commands = commands
        self.preferences = preferences
        self.selectedCommandID = selectedCommandID
        let key = axis == .horizontal ? PreferenceKey.horizontalExpanded : PreferenceKey.verticalExpanded
        self.isExpanded = preferences.value(for: key) as? Bool ?? true
        super.init(frame: .zero)
        build()
    }

    required init?(coder: NSCoder) { nil }

    private func build() {
        let container = NSStackView()
        container.orientation = .vertical
        container.alignment = .leading
        container.spacing = 6
        container.translatesAutoresizingMaskIntoConstraints = false

        let header = makeHeader()
        let rows = makeRows()
        rows.isHidden = !isExpanded

        container.addArrangedSubview(header)
        container.addArrangedSubview(rows)
        header.widthAnchor.constraint(equalTo: container.widthAnchor).isActive = true
        rows.widthAnchor.constraint(equalTo: container.widthAnchor).isActive = true

        addSubview(container)
        NSLayoutConstraint.activate([
            container.leadingAnchor.constraint(equalTo: leadingAnchor),
            container.trailingAnchor.constraint(equalTo: trailingAnchor),
            container.topAnchor.constraint(equalTo: topAnchor),
            container.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    private func makeHeader() -> NSView {
        // command:list:section.axis.title.horizontal / .vertical
        let title = NSTextField(labelWithString:
            Localization.string("command:list:section.axis.title.\(axis.rawValue)"))
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.textColor = .secondaryLabelColor

        let activeCount = commands.filter { !$0.isDivider }.count
        let badge = NSTextField(labelWithString: "\(activeCount)")
        badge.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        badge.textColor = .tertiaryLabelColor
        countLabel = badge

        let expand = NSButton(image: NSImage(systemSymbolName: isExpanded ? "chevron.down" : "chevron.right",
                                             accessibilityDescription: nil) ?? NSImage(),
                              target: self,
                              action: #selector(toggleExpanded))
        expand.isBordered = false
        expand.contentTintColor = .secondaryLabelColor
        expand.toolTip = Localization.string(isExpanded
            ? "command:list:section:header.expandButton.tooltip.collapse"
            : "command:list:section:header.expandButton.tooltip.expand")
        expand.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            expand.widthAnchor.constraint(equalToConstant: 20),
            expand.heightAnchor.constraint(equalToConstant: 20),
        ])
        expandButton = expand

        let add = NSButton(image: NSImage(systemSymbolName: "plus.circle",
                                          accessibilityDescription: nil) ?? NSImage(),
                           target: self,
                           action: #selector(showAddMenu(_:)))
        add.isBordered = false
        add.contentTintColor = .secondaryLabelColor
        add.toolTip = Localization.string("command:list:section:header.addButton.tooltip")
        add.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            add.widthAnchor.constraint(equalToConstant: 20),
            add.heightAnchor.constraint(equalToConstant: 20),
        ])

        let row = NSStackView(views: [title, badge, NSView(), expand, add])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 6
        row.edgeInsets = NSEdgeInsets(top: 2, left: 6, bottom: 4, right: 4)
        row.translatesAutoresizingMaskIntoConstraints = false
        title.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        return row
    }

    private func makeRows() -> NSView {
        rowsStack.orientation = .vertical
        rowsStack.alignment = .leading
        rowsStack.spacing = 3
        rowsStack.arrangedSubviews.forEach {
            rowsStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        rowViews.removeAll()
        for command in commands {
            let row = CommandRowView(command: command,
                                     axis: axis,
                                     preferences: preferences,
                                     section: self)
            row.isSelected = command.id == selectedCommandID
            rowViews.append(row)
            rowsStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: rowsStack.widthAnchor).isActive = true
        }
        return rowsStack
    }

    func filterCommands(matching query: String) {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if query != filterQuery { cancelActiveReorder() }
        filterQuery = query
        for row in rowViews {
            row.isHidden = !query.isEmpty && !row.matches(query)
        }
        if !query.isEmpty { clearDropTarget() }
        layoutSubtreeIfNeeded()
    }

    var hasVisibleMatch: Bool {
        rowViews.contains { !$0.isHidden }
    }

    private func updateSelection() {
        for row in rowViews {
            let shouldSelect = (row.commandID == selectedCommandID)
            if row.isSelected != shouldSelect {
                row.isSelected = shouldSelect
            }
        }
    }

    func select(_ command: CommandSpec) {
        guard !command.isDivider else { return }
        selectedCommandID = command.id
        onSelect?(command)
    }

    func update(command: CommandSpec) {
        if let index = commands.firstIndex(where: { $0.id == command.id }) { commands[index] = command }
        rowViews.first(where: { $0.commandID == command.id })?.update(command: command)
    }

    func canMove(_ command: CommandSpec, by offset: Int) -> Bool {
        guard isExpanded, filterQuery.isEmpty, offset != 0 else { return false }
        let items = command.axis == .horizontal
            ? preferences.horizontalCommands
            : preferences.verticalCommands
        guard let index = items.firstIndex(where: { $0.id == command.id }) else { return false }
        return items.indices.contains(index + offset)
    }

    func canBeginReorder(_ command: CommandSpec) -> Bool {
        guard isExpanded, filterQuery.isEmpty,
              let row = rowViews.first(where: { $0.commandID == command.id }) else { return false }
        return !row.isHidden
    }

    private func autoscrollDocument(at windowPoint: CGPoint) {
        var candidate: NSView? = self
        var scrollView: NSScrollView?
        while let view = candidate {
            if let found = view as? NSScrollView {
                scrollView = found
                break
            }
            candidate = view.superview
        }
        guard let scrollView,
              let document = scrollView.documentView else { return }
        let clipView = scrollView.contentView

        let clipBounds = clipView.bounds
        let point = clipView.convert(windowPoint, from: nil)
        guard clipBounds.minX <= point.x, point.x <= clipBounds.maxX else { return }
        let edgeZone: CGFloat = 24
        let direction: CGFloat
        if clipView.isFlipped {
            if point.y <= clipBounds.minY + edgeZone { direction = -1 }
            else if point.y >= clipBounds.maxY - edgeZone { direction = 1 }
            else { return }
        } else {
            if point.y <= clipBounds.minY + edgeZone { direction = 1 }
            else if point.y >= clipBounds.maxY - edgeZone { direction = -1 }
            else { return }
        }

        let maxOrigin = max(0, document.bounds.height - clipBounds.height)
        let nextY = min(maxOrigin, max(0, clipBounds.origin.y + direction * 24))
        guard nextY != clipBounds.origin.y else { return }
        clipView.scroll(to: NSPoint(x: clipBounds.origin.x, y: nextY))
        scrollView.reflectScrolledClipView(clipView)
    }

    func beginReorder(_ command: CommandSpec, from startPoint: CGPoint,
                      currentPoint: CGPoint) {
        guard activeDrag == nil,
              canBeginReorder(command),
              let index = rowViews.firstIndex(where: { $0.commandID == command.id }),
              let row = rowViews.first(where: { $0.commandID == command.id }),
              let host = window?.contentView else { return }

        window?.displayIfNeeded()
        guard row.bounds.width > 0, row.bounds.height > 0,
              let rep = row.bitmapImageRepForCachingDisplay(in: row.bounds) else { return }
        row.cacheDisplay(in: row.bounds, to: rep)
        let image = NSImage(size: row.bounds.size)
        image.addRepresentation(rep)

        let rowFrameInWindow = row.convert(row.bounds, to: nil)
        let rowFrameInHost = host.convert(rowFrameInWindow, from: nil)
        let startInHost = host.convert(startPoint, from: nil)
        let placeholder = CommandRowDragPlaceholder(frame: rowFrameInHost)
        placeholder.identifier = NSUserInterfaceItemIdentifier("command.row.drag-placeholder")
        placeholder.translatesAutoresizingMaskIntoConstraints = false
        let placeholderConstraints = [
            placeholder.widthAnchor.constraint(equalTo: rowsStack.widthAnchor),
            placeholder.heightAnchor.constraint(equalToConstant: row.bounds.height),
        ]

        let sourceArrangedIndex = rowsStack.arrangedSubviews.firstIndex(of: row) ?? index
        rowsStack.removeArrangedSubview(row)
        row.alphaValue = 0
        rowsStack.insertArrangedSubview(placeholder,
                                        at: min(sourceArrangedIndex, rowsStack.arrangedSubviews.count))
        NSLayoutConstraint.activate(placeholderConstraints)

        let preview = CommandRowDragSnapshotView(frame: rowFrameInHost, image: image)
        preview.identifier = NSUserInterfaceItemIdentifier("command.row.drag-preview")
        preview.imageScaling = .scaleAxesIndependently
        preview.alphaValue = 0.86
        preview.wantsLayer = true
        preview.layer?.shadowColor = NSColor.black.cgColor
        preview.layer?.shadowOpacity = 0.22
        preview.layer?.shadowRadius = 9
        preview.layer?.shadowOffset = CGSize(width: 0, height: -3)
        host.addSubview(preview, positioned: .above, relativeTo: nil)

        let pointerOffset = CGPoint(x: startInHost.x - rowFrameInHost.minX,
                                    y: startInHost.y - rowFrameInHost.minY)
        activeDrag = CommandRowDragSession(commandID: command.id,
                                           originalIndex: index,
                                           sourceRow: row,
                                           placeholder: placeholder,
                                           placeholderConstraints: placeholderConstraints,
                                           preview: preview,
                                           overlayHost: host,
                                           pointerOffset: pointerOffset)
        updateDropTarget(at: currentPoint)
        rowsStack.layoutSubtreeIfNeeded()
    }

    private func updateDragPreview(at windowPoint: CGPoint) {
        guard let session = activeDrag, let host = session.overlayHost else { return }
        let point = host.convert(windowPoint, from: nil)
        session.preview.setFrameOrigin(NSPoint(x: point.x - session.pointerOffset.x,
                                               y: point.y - session.pointerOffset.y))
    }

    private func destinationIndex(at windowPoint: CGPoint,
                                  for session: CommandRowDragSession) -> Int? {
        guard window != nil else { return nil }
        let point = convert(windowPoint, from: nil)
        let rowsBounds = convert(rowsStack.bounds, from: rowsStack)
        guard bounds.contains(point), rowsBounds.contains(point) else { return nil }

        let pointInStack = rowsStack.convert(windowPoint, from: nil)
        let placeholderIndex = rowsStack.arrangedSubviews.firstIndex(of: session.placeholder)
        if session.placeholder.frame.contains(pointInStack), let placeholderIndex {
            return placeholderIndex
        }

        let rows = rowsStack.arrangedSubviews.filter {
            $0 !== session.placeholder
        }.compactMap { $0 as? CommandRowView }
        guard let target = rows.min(by: { lhs, rhs in
            let lhsY = lhs.convert(CGPoint(x: lhs.bounds.midX, y: lhs.bounds.midY), to: nil).y
            let rhsY = rhs.convert(CGPoint(x: rhs.bounds.midX, y: rhs.bounds.midY), to: nil).y
            return abs(lhsY - windowPoint.y) < abs(rhsY - windowPoint.y)
        }), let targetIndex = rows.firstIndex(of: target) else { return nil }

        let targetY = target.convert(CGPoint(x: target.bounds.midX,
                                             y: target.bounds.midY), to: nil).y
        let targetCommandIndex = commands.firstIndex(where: { $0.id == target.commandID }) ?? targetIndex
        let afterTarget: Bool
        if abs(windowPoint.y - targetY) < 0.5 {
            afterTarget = session.originalIndex < targetCommandIndex
        } else {
            afterTarget = windowPoint.y < targetY
        }
        return min(rows.count, targetIndex + (afterTarget ? 1 : 0))
    }

    private func movePlaceholder(for session: CommandRowDragSession, to index: Int) {
        let arranged = rowsStack.arrangedSubviews
        guard let currentIndex = arranged.firstIndex(of: session.placeholder),
              currentIndex != index else { return }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.14
            context.allowsImplicitAnimation = true
            rowsStack.removeArrangedSubview(session.placeholder)
            rowsStack.insertArrangedSubview(session.placeholder,
                                            at: min(index, rowsStack.arrangedSubviews.count))
            rowsStack.animator().layoutSubtreeIfNeeded()
        }
    }

    func updateDropTarget(at windowPoint: CGPoint) {
        guard let session = activeDrag, !session.isFinishing else { return }
        autoscrollDocument(at: windowPoint)
        updateDragPreview(at: windowPoint)
        guard let command = commands.first(where: { $0.id == session.commandID }),
              canBeginReorder(command),
              let index = destinationIndex(at: windowPoint, for: session) else {
            session.placeholder.isValidTarget = false
            session.preview.isLandingDestination = false
            session.hasValidDestination = false
            clearDropTarget()
            return
        }
        session.placeholder.isValidTarget = true
        session.preview.isLandingDestination = true
        session.hasValidDestination = true
        movePlaceholder(for: session, to: index)
    }

    private func clearDropTarget() {
        dropTargetRow?.isDropTarget = false
        dropTargetRow = nil
    }

    private func endActiveReorder(_ session: CommandRowDragSession, committing: Bool) {
        guard activeDrag === session else { return }
        let proposedDestination = rowsStack.arrangedSubviews.firstIndex(of: session.placeholder)
            ?? session.originalIndex
        let shouldCommit = committing && session.hasValidDestination
        let destination = shouldCommit ? proposedDestination : session.originalIndex
        session.preview.removeFromSuperview()
        rowsStack.removeArrangedSubview(session.placeholder)
        NSLayoutConstraint.deactivate(session.placeholderConstraints)
        session.placeholder.removeFromSuperview()
        session.sourceRow.alphaValue = 1
        rowsStack.insertArrangedSubview(session.sourceRow,
                                        at: min(destination, rowsStack.arrangedSubviews.count))
        rowsStack.layoutSubtreeIfNeeded()
        activeDrag = nil
        clearDropTarget()

        guard shouldCommit,
              commands.indices.contains(session.originalIndex),
              destination != session.originalIndex,
              let currentIndex = commands.firstIndex(where: { $0.id == session.commandID }),
              let rowIndex = rowViews.firstIndex(where: { $0.commandID == session.commandID }) else { return }

        let command = commands.remove(at: currentIndex)
        commands.insert(command, at: min(destination, commands.count))
        let row = rowViews.remove(at: rowIndex)
        rowViews.insert(row, at: min(destination, rowViews.count))
        onReorder?(command, min(destination, commands.count - 1))
    }

    func cancelActiveReorder() {
        guard let session = activeDrag else { return }
        endActiveReorder(session, committing: false)
    }

    func finishReorder(_ command: CommandSpec, at windowPoint: CGPoint) {
        guard activeDrag?.commandID == command.id else { return }
        updateDropTarget(at: windowPoint)
        guard let session = activeDrag,
              session.hasValidDestination,
              let destination = rowsStack.arrangedSubviews.firstIndex(of: session.placeholder),
              destination != session.originalIndex,
              let host = session.overlayHost else {
            cancelActiveReorder()
            return
        }

        session.isFinishing = true
        let destinationInWindow = session.placeholder.convert(session.placeholder.bounds, to: nil)
        let destinationInHost = host.convert(destinationInWindow, from: nil)
        let duration: TimeInterval = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.18
        guard duration > 0 else {
            session.preview.frame = destinationInHost
            endActiveReorder(session, committing: true)
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.allowsImplicitAnimation = true
            session.preview.animator().frame = destinationInHost
        } completionHandler: { [weak self, weak session] in
            guard let self, let session else { return }
            self.endActiveReorder(session, committing: true)
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { cancelActiveReorder() }
        super.viewWillMove(toWindow: newWindow)
    }

    // MARK: Actions

    @objc private func toggleExpanded() {
        cancelActiveReorder()
        let key = axis == .horizontal ? PreferenceKey.horizontalExpanded : PreferenceKey.verticalExpanded
        preferences.setValue(!isExpanded, for: key)
        isExpanded.toggle()
        clearDropTarget()
        rowsStack.isHidden = !isExpanded
        expandButton?.image = NSImage(systemSymbolName: isExpanded ? "chevron.down" : "chevron.right",
                                      accessibilityDescription: nil) ?? NSImage()
        expandButton?.toolTip = Localization.string(isExpanded
            ? "command:list:section:header.expandButton.tooltip.collapse"
            : "command:list:section:header.expandButton.tooltip.expand")
    }

    @objc private func showAddMenu(_ sender: NSButton) {
        makeAddMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height), in: sender)
    }

    func makeAddMenu() -> NSMenu {
        let menu = NSMenu()
        let commandItem = NSMenuItem(title: Localization.string("command:list:section:header:popover.item.title.command"),
                                     action: #selector(addCommand), keyEquivalent: "")
        commandItem.target = self
        let dividerItem = NSMenuItem(title: Localization.string("command:list:section:header:popover.item.title.divider"),
                                     action: #selector(addDivider), keyEquivalent: "")
        dividerItem.target = self
        menu.addItem(commandItem)
        menu.addItem(dividerItem)
        return menu
    }

    @objc private func addCommand() { onAdd?(.command) }
    @objc private func addDivider() { onAdd?(.divider) }
}

private final class CommandRowDragSession {
    let commandID: UUID
    let originalIndex: Int
    let sourceRow: CommandRowView
    let placeholder: CommandRowDragPlaceholder
    let placeholderConstraints: [NSLayoutConstraint]
    let preview: CommandRowDragSnapshotView
    weak var overlayHost: NSView?
    let pointerOffset: CGPoint
    var hasValidDestination = false
    var isFinishing = false

    init(commandID: UUID, originalIndex: Int, sourceRow: CommandRowView,
         placeholder: CommandRowDragPlaceholder,
         placeholderConstraints: [NSLayoutConstraint],
         preview: CommandRowDragSnapshotView, overlayHost: NSView?,
         pointerOffset: CGPoint) {
        self.commandID = commandID
        self.originalIndex = originalIndex
        self.sourceRow = sourceRow
        self.placeholder = placeholder
        self.placeholderConstraints = placeholderConstraints
        self.preview = preview
        self.overlayHost = overlayHost
        self.pointerOffset = pointerOffset
    }
}

private final class CommandRowDragPlaceholder: NSView {
    var isValidTarget = false { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1),
                                xRadius: 6, yRadius: 6)
        NSColor.controlAccentColor.withAlphaComponent(isValidTarget ? 0.12 : 0.06).setFill()
        path.fill()
        NSColor.controlAccentColor.withAlphaComponent(isValidTarget ? 0.9 : 0.32).setStroke()
        path.lineWidth = 1.5
        path.stroke()
    }
}

private final class CommandRowDragSnapshotView: NSImageView {
    var isLandingDestination = false { didSet { needsDisplay = true } }

    init(frame: NSRect, image: NSImage) {
        super.init(frame: frame)
        self.image = image
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard isLandingDestination else { return }
        NSColor.white.withAlphaComponent(0.85).setStroke()
        let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75),
                                   xRadius: 6, yRadius: 6)
        outline.lineWidth = 1.5
        outline.stroke()
    }
}

// MARK: - Row

private final class CommandRowView: NSView {

    private var command: CommandSpec
    private let axis: CommandAxis
    private let preferences: Preferences
    private weak var section: CommandListSectionView?
    private weak var titleField: NSTextField?
    private weak var shortcutField: NSTextField?
    private var actionButtons: [NSButton] = []
    private weak var backgroundView: ClickableView?
    private weak var menuBarButton: NSButton?
    private var isHovered = false
    var isDropTarget = false {
        didSet { backgroundView?.isDropTarget = isDropTarget }
    }
    var isSelected = false {
        didSet {
            guard oldValue != isSelected else { return }
            backgroundView?.isSelected = isSelected
            refreshTitleAppearance()
            refreshVisibilityButtons()
        }
    }
    var commandID: UUID { command.id }
    func matches(_ query: String) -> Bool {
        !command.isDivider && command.displayName.localizedCaseInsensitiveContains(query)
    }

    init(command: CommandSpec, axis: CommandAxis, preferences: Preferences, section: CommandListSectionView) {
        self.command = command
        self.axis = axis
        self.preferences = preferences
        self.section = section
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier("command.row.context")
        build()
    }

    required init?(coder: NSCoder) { nil }

    private func build() {
        let resolved = command.isDivider
            ? Localization.string("command:content:title.divider")
            : command.displayName
        let title = NSTextField(labelWithString: resolved)
        titleField = title
        title.placeholderString = Localization.string("command:list:section:row.textField.placeholder")
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        title.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let menuBar = iconButton(symbol: "menubar.rectangle",
                                 enabled: command.visibleInMenuBar?.enabled ?? true,
                                 tooltipEnabled: "command:list:section:row.button.visibleInMenuBar.tooltip.enabled",
                                 tooltipDisabled: "command:list:section:row.button.visibleInMenuBar.tooltip.disabled")
        menuBar.identifier = NSUserInterfaceItemIdentifier("menuBar")
        menuBar.target = self
        menuBar.action = #selector(toggleMenuBar)
        menuBarButton = menuBar

        let removeAllowed = command.isRemovable || command.isDivider
            || Foggles.isEnabled("displayDisabledCommandButton")
        let removeButton = iconButton(symbol: "minus.circle",
                                      enabled: removeAllowed,
                                      tooltipEnabled: "command:list:section:row.button.remove.tooltip.enabled",
                                      tooltipDisabled: "command:list:section:row.button.remove.tooltip.disabled")
        removeButton.isEnabled = removeAllowed
        removeButton.target = self
        removeButton.action = #selector(removeCommand)

        let shortcut = NSTextField(labelWithString: command.keyboardShortcut?.enabled == true ? command.keyboardShortcut?.shortcut.map(ShortcutFieldView.describe) ?? "" : "")
        shortcut.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
        shortcut.textColor = .tertiaryLabelColor
        shortcut.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        shortcutField = shortcut
        actionButtons = [removeButton]
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 4
        row.distribution = .fill
        row.detachesHiddenViews = false
        for subview in [title, shortcut, removeButton, menuBar] {
            row.addArrangedSubview(subview)
        }
        removeButton.isHidden = !isSelected
        row.translatesAutoresizingMaskIntoConstraints = false

        let background = ClickableView()
        backgroundView = background
        background.command = command
        background.axis = axis
        background.isSelected = isSelected
        background.translatesAutoresizingMaskIntoConstraints = false
        background.onContextMenu = { [weak self] event in self?.menu(for: event) }
        background.onHover = { [weak self] hovering in
            guard let self else { return }
            self.isHovered = hovering
            self.refreshVisibilityButtons()
        }
        if !command.isDivider {
            background.onClick = { [weak self] in
                guard let self else { return }
                self.section?.select(self.command)
            }
        }
        background.canBeginReorder = { [weak self] in
            guard let self else { return false }
            return self.section?.canBeginReorder(self.command) ?? false
        }
        background.onReorderBegan = { [weak self] start, current in
            guard let self else { return }
            self.section?.beginReorder(self.command, from: start, currentPoint: current)
        }
        background.onReorderChanged = { [weak self] point in
            self?.section?.updateDropTarget(at: point)
        }
        background.onReorderEnded = { [weak self] point in
            guard let self else { return }
            self.section?.finishReorder(self.command, at: point)
        }
        background.onReorderCancelled = { [weak self] in
            self?.section?.cancelActiveReorder()
        }
        background.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: command.isDivider ? 10 : 25),
            row.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -8),
            row.topAnchor.constraint(equalTo: background.topAnchor, constant: command.isDivider ? 2 : 4),
            row.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: command.isDivider ? -2 : -4),
        ])
        addSubview(background)
        NSLayoutConstraint.activate([
            background.leadingAnchor.constraint(equalTo: leadingAnchor),
            background.trailingAnchor.constraint(equalTo: trailingAnchor),
            background.topAnchor.constraint(equalTo: topAnchor),
            background.bottomAnchor.constraint(equalTo: bottomAnchor),
            heightAnchor.constraint(equalToConstant: command.isDivider ? 20 : 32),
        ])

        refreshTitleAppearance()
        refreshVisibilityButtons()
    }

    private func iconButton(symbol: String, enabled: Bool,
                            tooltipEnabled: String, tooltipDisabled: String) -> NSButton {
        let button = NSButton(image: NSImage(systemSymbolName: symbol,
                                             accessibilityDescription: nil) ?? NSImage(),
                              target: nil, action: nil)
        button.isBordered = false
        button.contentTintColor = enabled ? .secondaryLabelColor : .quaternaryLabelColor
        button.toolTip = Localization.string(enabled ? tooltipEnabled : tooltipDisabled)
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 18),
            button.heightAnchor.constraint(equalToConstant: 18),
        ])
        return button
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard !command.isDivider else { return nil }
        let menu = NSMenu()
        let moveUp = NSMenuItem(title: Localization.string("command:list:section.row.move.up.title"),
                                action: #selector(moveCommand(_:)), keyEquivalent: "")
        moveUp.target = self
        moveUp.representedObject = -1
        moveUp.isEnabled = section?.canMove(command, by: -1) ?? false
        let moveDown = NSMenuItem(title: Localization.string("command:list:section.row.move.down.title"),
                                  action: #selector(moveCommand(_:)), keyEquivalent: "")
        moveDown.target = self
        moveDown.representedObject = 1
        moveDown.isEnabled = section?.canMove(command, by: 1) ?? false
        menu.addItem(moveUp)
        menu.addItem(moveDown)
        return menu
    }

    @objc private func moveCommand(_ sender: NSMenuItem) {
        guard let offset = sender.representedObject as? Int else { return }
        section?.onMove?(command, offset)
    }

    @objc private func toggleMenuBar() {
        var updated = command
        var feature = updated.visibleInMenuBar ?? CommandFeature()
        feature.enabled.toggle()
        updated.visibleInMenuBar = feature
        save(updated)
    }

    @objc private func removeCommand() {
        guard command.isRemovable || command.isDivider else {
            NSLog("Special command cannot be deleted.")
            return
        }
        section?.onDelete?(command)
    }

    private func save(_ updated: CommandSpec) {
        command = updated
        refreshVisibilityButtons()
        section?.onCommandChange?(updated)
    }

    func update(command: CommandSpec) {
        guard command.id == self.command.id else { return }
        self.command = command
        backgroundView?.command = command
        backgroundView?.needsDisplay = true
        refreshTitle()
        refreshTitleAppearance()
        refreshVisibilityButtons()
    }

    private func refreshTitle() {
        titleField?.stringValue = command.isDivider
            ? Localization.string("command:content:title.divider")
            : command.displayName
    }

    private func refreshTitleAppearance() {
        if command.isDivider {
            titleField?.font = .systemFont(ofSize: 10, weight: .medium)
            titleField?.textColor = .tertiaryLabelColor
            titleField?.alphaValue = isHovered ? 0.85 : 0.0
        } else {
            titleField?.font = .systemFont(ofSize: 12.5, weight: isSelected ? .semibold : .regular)
            titleField?.textColor = .labelColor
            titleField?.alphaValue = 1.0
        }
    }

    private func refreshVisibilityButtons() {
        shortcutField?.stringValue = command.keyboardShortcut?.enabled == true ? command.keyboardShortcut?.shortcut.map(ShortcutFieldView.describe) ?? "" : ""
        shortcutField?.textColor = isSelected ? .controlAccentColor : .tertiaryLabelColor
        let showActions = isHovered || isSelected
        let removeAllowed = command.isRemovable || command.isDivider
            || Foggles.isEnabled("displayDisabledCommandButton")
        let tint: NSColor = isSelected ? .controlAccentColor : .secondaryLabelColor
        for button in actionButtons {
            button.isHidden = !showActions
            button.isEnabled = removeAllowed
            button.alphaValue = removeAllowed ? 1.0 : 0.35
            button.contentTintColor = removeAllowed ? tint : .quaternaryLabelColor
        }
        if command.isDivider {
            titleField?.alphaValue = isHovered ? 0.85 : 0.0
            menuBarButton?.isHidden = true
            return
        }
        menuBarButton?.isHidden = false
        let menuBarEnabled = command.visibleInMenuBar?.enabled ?? true
        menuBarButton?.contentTintColor = menuBarEnabled ? tint : .quaternaryLabelColor
        menuBarButton?.alphaValue = menuBarEnabled ? (showActions ? 0.95 : 0.55) : 0.30
        menuBarButton?.toolTip = Localization.string(menuBarEnabled
            ? "command:list:section:row.button.visibleInMenuBar.tooltip.enabled"
            : "command:list:section:row.button.visibleInMenuBar.tooltip.disabled")
    }
}

/// Transparent view that reports clicks and renders native selection/hover pills plus the leading layout icon.
final class ClickableView: NSView {
    var onClick: (() -> Void)?
    var onHover: ((Bool) -> Void)?
    var onContextMenu: ((NSEvent) -> NSMenu?)?
    var canBeginReorder: (() -> Bool)?
    var onReorderBegan: ((CGPoint, CGPoint) -> Void)?
    var onReorderChanged: ((CGPoint) -> Void)?
    var onReorderEnded: ((CGPoint) -> Void)?
    var onReorderCancelled: (() -> Void)?
    var command: CommandSpec?
    var axis: CommandAxis = .horizontal
    var isSelected = false {
        didSet {
            guard oldValue != isSelected else { return }
            needsDisplay = true
        }
    }
    private var hover = false {
        didSet {
            guard oldValue != hover else { return }
            needsDisplay = true
        }
    }
    private var dragOrigin: CGPoint?
    private var dragEligible = false
    private var hasMovedForReorder = false
    private weak var previousFirstResponder: NSResponder?
    private let reorderThreshold: CGFloat = 4
    var isDropTarget = false {
        didSet {
            guard oldValue != isDropTarget else { return }
            needsDisplay = true
        }
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func mouseDown(with event: NSEvent) {
        onClick?()
        dragOrigin = event.locationInWindow
        dragEligible = canBeginReorder?() ?? false
        hasMovedForReorder = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard dragEligible, let dragOrigin else { return }
        let delta = hypot(event.locationInWindow.x - dragOrigin.x,
                          event.locationInWindow.y - dragOrigin.y)
        if delta >= reorderThreshold && !hasMovedForReorder {
            hasMovedForReorder = true
            previousFirstResponder = window?.firstResponder
            _ = window?.makeFirstResponder(self)
            onReorderBegan?(dragOrigin, event.locationInWindow)
        }
        guard hasMovedForReorder else { return }
        onReorderChanged?(event.locationInWindow)
    }

    override func mouseUp(with event: NSEvent) {
        let shouldEndReorder = dragEligible && hasMovedForReorder
        dragOrigin = nil
        dragEligible = false
        hasMovedForReorder = false
        restorePreviousFirstResponder()
        if shouldEndReorder { onReorderEnded?(event.locationInWindow) }
    }

    override func cancelOperation(_ sender: Any?) {
        let shouldCancelReorder = dragEligible && hasMovedForReorder
        dragOrigin = nil
        dragEligible = false
        hasMovedForReorder = false
        restorePreviousFirstResponder()
        if shouldCancelReorder { onReorderCancelled?() }
    }

    private func restorePreviousFirstResponder() {
        guard window?.firstResponder === self else {
            previousFirstResponder = nil
            return
        }
        if let previousFirstResponder, previousFirstResponder !== self {
            _ = window?.makeFirstResponder(previousFirstResponder)
        }
        self.previousFirstResponder = nil
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        onContextMenu?(event) ?? super.menu(for: event)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hover = true; onHover?(true) }
    override func mouseExited(with event: NSEvent) { hover = false; onHover?(false) }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        if hover || isSelected {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let pillRect = bounds.insetBy(dx: 0.5, dy: 0.5)

            if isSelected {
                SettingsDesign.selectedRow.setFill()
                NSBezierPath(roundedRect: pillRect, xRadius: 6, yRadius: 6).fill()
                NSColor.controlAccentColor.withAlphaComponent(0.28).setStroke()
                let outline = NSBezierPath(roundedRect: pillRect, xRadius: 6, yRadius: 6)
                outline.lineWidth = 0.7
                outline.stroke()
            } else if hover {
                NSColor.labelColor.withAlphaComponent(isDark ? 0.07 : 0.045).setFill()
                NSBezierPath(roundedRect: pillRect, xRadius: 6.5, yRadius: 6.5).fill()
            }
        }

        if isDropTarget && !isSelected {
            NSColor.controlAccentColor.withAlphaComponent(0.09).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5),
                         xRadius: 5, yRadius: 5).fill()
        }

        guard let command else { return }
        let accent: NSColor = isSelected ? .controlAccentColor : .secondaryLabelColor
        let iconBounds = NSRect(x: 6.5, y: round((bounds.height - 10) / 2), width: 13, height: 10)

        if command.isDivider {
            let lineStartX: CGFloat = hover ? 56 : 10
            let lineEndX: CGFloat = bounds.maxX - (hover ? 32 : 10)
            if lineEndX > lineStartX {
                SettingsDesign.hairline.setFill()
                NSRect(x: lineStartX, y: floor(bounds.midY), width: lineEndX - lineStartX, height: 1).fill()
            }
            return
        }

        accent.withAlphaComponent(isSelected ? 0.65 : 0.42).setStroke()
        let border = NSBezierPath(roundedRect: iconBounds, xRadius: 1.8, yRadius: 1.8)
        border.lineWidth = 1.0
        border.stroke()

        let inner = iconBounds.insetBy(dx: 1.5, dy: 1.5)
        guard inner.width > 0, inner.height > 0 else { return }
        accent.withAlphaComponent(isSelected ? 0.98 : 0.78).setFill()
        if let segments = command.targetArea?.area?.segments, !segments.isEmpty {
            for segment in segments {
                let f = segment.frame
                let resolution = f.resolution(for: axis)
                let cols = CGFloat(max(1, resolution.columns))
                let rows = CGFloat(max(1, resolution.rows))
                let rect = NSRect(
                    x: inner.minX + (CGFloat(f.origin.x) / cols) * inner.width,
                    y: inner.minY + (CGFloat(f.origin.y) / rows) * inner.height,
                    width: max(2, (CGFloat(f.size.width) / cols) * inner.width),
                    height: max(2, (CGFloat(f.size.height) / rows) * inner.height)
                )
                rect.fill()
            }
        } else {
            inner.insetBy(dx: 1.5, dy: 1.2).fill()
        }

    }
}
