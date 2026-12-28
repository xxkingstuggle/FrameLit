// MenuBuilder.swift
// FrameLit

import AppKit
import Foundation

// MARK: - Model

/// Mirrors `MenuBuilder.MenuItem`.
enum MenuItem {
    case command(FrameLitMenuItem)
    case separator
}

/// One command row plus its presentation state.
struct FrameLitMenuItem {
    var title: String
    var icon: NSImage?
    var pulsing: Bool = false
    var highlighted: Bool = false
    var axis: CommandAxis?
    var category: CommandCategory
    var specialType: SpecialCommandType?
    var commandID: UUID?
    var action: (() -> Void)?

    /// Build a row from a command spec.
    static func make(from command: CommandSpec,
                     icon: NSImage?,
                     action: @escaping () -> Void) -> FrameLitMenuItem {
        FrameLitMenuItem(title: command.displayName,
                       icon: icon,
                       axis: command.axis,
                       category: command.category,
                       specialType: command.specialType,
                       commandID: command.id,
                       action: action)
    }
}

// MARK: - View

/// Content for a menu row. The containing NSMenu supplies material, hover and
/// keyboard interaction; this view never creates a second visual-effect layer.
final class MenuItemView: NSView {

    let item: FrameLitMenuItem

    private let titleLabel = NSTextField(labelWithString: "")
    private let iconView = NSImageView()
    private let shortcutLabel = NSTextField(labelWithString: "")

    /// Derived from hover + the model's `highlighted` flag by `updateAppearance()`.
    /// It has no observer: `updateAppearance()` assigns it, and a `didSet` that
    /// called back into `updateAppearance()` recursed until the stack overflowed
    /// (SIGSEGV, 0.1.2) on the first `mouseEntered`.
    private(set) var showsHighlight = false

    private var isHovered = false {
        didSet { updateAppearance() }
    }

    private var pulseTimer: Timer?

    init(item: FrameLitMenuItem, shortcut: String?) {
        self.item = item
        super.init(frame: NSRect(x: 0, y: 0, width: 220, height: 26))
        wantsLayer = true

        iconView.image = item.icon
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.stringValue = item.title
        titleLabel.font = .menuFont(ofSize: 13)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        shortcutLabel.stringValue = shortcut ?? ""
        shortcutLabel.font = .menuFont(ofSize: 13)
        shortcutLabel.textColor = .tertiaryLabelColor
        shortcutLabel.alignment = .right
        shortcutLabel.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 3, left: 10, bottom: 3, right: 10)
        stack.translatesAutoresizingMaskIntoConstraints = false

        if item.icon != nil {
            stack.addArrangedSubview(iconView)
            NSLayoutConstraint.activate([
                iconView.widthAnchor.constraint(equalToConstant: 16),
                iconView.heightAnchor.constraint(equalToConstant: 16),
            ])
        }
        stack.addArrangedSubview(titleLabel)
        stack.addArrangedSubview(NSView())
        stack.addArrangedSubview(shortcutLabel)
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            heightAnchor.constraint(equalToConstant: 26),
        ])

        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
        if item.pulsing { startPulse() }
    }

    required init?(coder: NSCoder) { nil }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    override func mouseUp(with event: NSEvent) {
        if item.action != nil {
            enclosingMenuItem?.menu?.cancelTracking()
            item.action?()
        } else {
            super.mouseUp(with: event)
        }
    }

    private func updateAppearance() {
        showsHighlight = isHovered || item.highlighted
        layer?.backgroundColor = showsHighlight
            ? NSColor.selectedContentBackgroundColor.cgColor
            : nil
        titleLabel.textColor = showsHighlight ? .selectedMenuItemTextColor : .labelColor
        shortcutLabel.textColor = showsHighlight ? .selectedMenuItemTextColor : .secondaryLabelColor
    }

    /// Mirrors `PulseAnimation`: "Pulse animation for %s started." /
    /// "Pulse animation for %s stopped."
    private func startPulse() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            alphaValue = 1.0
            return
        }
        NSLog("Pulse animation for %@ started.", item.title)
        var on = false
        let timer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in
            guard let self else { return }
            on.toggle()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.4
                self.animator().alphaValue = on ? 0.45 : 1.0
            }
        }
        timer.tolerance = 0.1
        pulseTimer = timer
    }

    func stopPulse() {
        guard pulseTimer != nil else { return }
        pulseTimer?.invalidate()
        pulseTimer = nil
        alphaValue = 1.0
        NSLog("Pulse animation for %@ stopped.", item.title)
    }

    deinit {
        pulseTimer?.invalidate()
    }
}

// MARK: - Builder

/// Turns the two command lists into menu items, honouring the per-command
/// visibility switches when rebuilding the status menu.
enum MenuBuilder {

    /// Install command rows into a menu as view-backed items.
    static func install(commands: [CommandSpec],
                        into menu: NSMenu,
                        visibility: (CommandSpec) -> Bool,
                        icon: (CommandSpec) -> NSImage?,
                        shortcut: (CommandSpec) -> String?,
                        target: AnyObject?,
                        action: Selector) {
        let startCount = menu.numberOfItems
        var pendingSeparator = false

        for command in commands {
            // Divider rows have their own menu-visibility setting too. Filter
            // first so hiding a divider cannot leave a stray separator behind.
            guard visibility(command) else { continue }
            if command.isDivider {
                pendingSeparator = menu.numberOfItems > startCount
                continue
            }
            if pendingSeparator {
                menu.addItem(.separator())
                pendingSeparator = false
            }
            let item = NSMenuItem(title: command.displayName, action: action, keyEquivalent: "")
            item.representedObject = command
            item.target = target
            item.image = icon(command)
            item.toolTip = command.displayName
            if let shortcut = command.keyboardShortcut?.shortcut,
               command.keyboardShortcut?.enabled == true {
                let equivalent = StatusMenu.appKitEquivalents(for: shortcut)
                item.keyEquivalent = equivalent.0
                item.keyEquivalentModifierMask = equivalent.1
            }
            menu.addItem(item)
        }
    }
}
