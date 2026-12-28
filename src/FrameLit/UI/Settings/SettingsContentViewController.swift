// SettingsContentViewController.swift
// FrameLit

import AppKit
import Combine
import Foundation
import SwiftUI

typealias SettingsContentViewController = SettingsViewModel

enum SettingsSidebarSelection: Hashable {
    case command(UUID)
    case preferences
    case about
}

/// Observable state and business actions driving `FrameLitRootView`.
final class SettingsViewModel: ObservableObject {

    enum NewItemKind {
        case command
        case divider
    }

    let preferences: Preferences
    weak var delegate: SettingsWindowDelegate?
    weak var parentWindow: NSWindow?

    @Published var selection: SettingsSidebarSelection? {
        didSet {
            if oldValue != selection {
                handleSelectionChanged()
            }
        }
    }
    @Published var searchQuery: String = "" {
        didSet {
            if isRecordingShortcut {
                cancelShortcutRecording()
            }
        }
    }
    @Published var previewFrame: GridFrame?
    @Published var isRecordingShortcut: Bool = false
    @Published var shortcutTakenCommandID: UUID?
    @Published var reduceTransparencyOverride: Bool = false

    let stageGridView: AreaGridView
    private(set) var enlargedEditorController: EnlargedGridWindowController?
    private var cancellables: Set<AnyCancellable> = []

    init(preferences: Preferences, delegate: SettingsWindowDelegate) {
        self.preferences = preferences
        self.delegate = delegate
        let initialCommand = (preferences.horizontalCommands + preferences.verticalCommands)
            .first { !$0.isDivider }
        let fallbackCommand = initialCommand ?? CommandSpec(axis: .horizontal, category: .custom, name: "")
        self.stageGridView = AreaGridView(axis: fallbackCommand.axis, command: fallbackCommand)
        if let initialCommand {
            self.selection = .command(initialCommand.id)
            self.stageGridView.preset = preferences.gridPreset(for: initialCommand)
        } else {
            self.selection = .preferences
        }

        preferences.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
                self?.syncStageGridWithSelection()
            }
            .store(in: &cancellables)

        stageGridView.onChange = { [weak self] updated in
            guard let self else { return }
            self.previewFrame = nil
            self.updateCommand(updated)
        }
        stageGridView.onPreviewChange = { [weak self] preview in
            self?.previewFrame = preview
        }
        stageGridView.onRemoveSegment = { [weak self] index in
            guard let self, let command = self.selectedCommand else { return }
            self.requestRemoveSegment(at: index, for: command)
        }
    }

    // MARK: Navigation & Filtering

    func activePane(for current: SettingsSidebarSelection? = nil) -> SidebarItem {
        switch current ?? selection {
        case .preferences:
            return .preferences
        case .about:
            return .about
        case .command, .none:
            return .commands
        }
    }

    var allCommands: [CommandSpec] {
        preferences.horizontalCommands + preferences.verticalCommands
    }

    var selectedCommand: CommandSpec? {
        guard case .command(let id) = selection else { return nil }
        return allCommands.first { $0.id == id && !$0.isDivider }
    }

    func commands(for axis: CommandAxis) -> [CommandSpec] {
        axis == .horizontal ? preferences.horizontalCommands : preferences.verticalCommands
    }

    func filteredCommands(for axis: CommandAxis) -> [CommandSpec] {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let source = commands(for: axis)
        guard !trimmed.isEmpty else { return source }
        return source.filter { command in
            guard !command.isDivider else { return false }
            if command.displayName.localizedCaseInsensitiveContains(trimmed) {
                return true
            }
            if let shortcut = command.keyboardShortcut?.shortcut,
               ShortcutFieldView.describe(shortcut).localizedCaseInsensitiveContains(trimmed) {
                return true
            }
            return false
        }
    }

    var hasAnySearchMatch: Bool {
        !filteredCommands(for: .horizontal).isEmpty || !filteredCommands(for: .vertical).isEmpty
    }

    func selectCommand(_ command: CommandSpec) {
        guard !command.isDivider else { return }
        selection = .command(command.id)
    }

    func selectPane(_ pane: SidebarItem) {
        switch pane {
        case .commands:
            if selectedCommand == nil {
                if let first = allCommands.first(where: { !$0.isDivider }) {
                    selection = .command(first.id)
                }
            }
        case .preferences:
            selection = .preferences
        case .about:
            selection = .about
        }
    }

    private func handleSelectionChanged() {
        previewFrame = nil
        isRecordingShortcut = false
        shortcutTakenCommandID = nil
        if let command = selectedCommand {
            if command.isSpecial {
                closeEnlargedGridEditor()
            }
            syncStageGrid(for: command)
        } else {
            closeEnlargedGridEditor()
        }
    }

    func syncStageGridWithSelection() {
        if let command = selectedCommand {
            syncStageGrid(for: command)
        } else if case .command = selection {
            if let fallback = allCommands.first(where: { !$0.isDivider }) {
                selection = .command(fallback.id)
            } else {
                selection = .preferences
            }
        }
    }

    private func syncStageGrid(for command: CommandSpec) {
        let activePreset = preferences.gridPreset(for: command)
        stageGridView.update(axis: command.axis, command: command)
        stageGridView.preset = activePreset
        enlargedEditorController?.update(command: command, preset: activePreset)
    }

    // MARK: Command Mutations

    func preset(for command: CommandSpec) -> GridPreset {
        preferences.gridPreset(for: command)
    }

    func setPreset(_ preset: GridPreset, for command: CommandSpec) {
        preferences.setGridPreset(preset, for: command)
        if selectedCommand?.id == command.id {
            stageGridView.preset = preset
            enlargedEditorController?.update(command: command, preset: preset)
        }
        objectWillChange.send()
    }

    func renameCommand(_ command: CommandSpec, to newName: String) {
        guard !command.isDivider else { return }
        let current = allCommands.first { $0.id == command.id } ?? command
        guard current.displayName != newName else { return }
        var updated = current
        updated.name = newName
        writeCommand(updated, notifyFullRuntime: false)
        delegate?.commandNameDidChange()
    }

    func updateCommand(_ updated: CommandSpec) {
        writeCommand(updated, notifyFullRuntime: true)
    }

    private func writeCommand(_ updated: CommandSpec, notifyFullRuntime: Bool) {
        if let idx = preferences.horizontalCommands.firstIndex(where: { $0.id == updated.id }) {
            preferences.horizontalCommands[idx] = updated
        } else if let idx = preferences.verticalCommands.firstIndex(where: { $0.id == updated.id }) {
            preferences.verticalCommands[idx] = updated
        }
        preferences.saveCommands()
        if notifyFullRuntime {
            delegate?.preferencesDidChange()
        }
        if selectedCommand?.id == updated.id {
            syncStageGrid(for: updated)
        }
        objectWillChange.send()
    }

    @discardableResult
    func addCommand(kind: NewItemKind, to axis: CommandAxis) -> CommandSpec {
        let created: CommandSpec
        switch kind {
        case .command:
            created = CommandSpec(
                axis: axis,
                category: .custom,
                name: Localization.string("command:default.name"),
                targetArea: CommandFeature(
                    available: true,
                    enabled: true,
                    area: CommandArea(segments: [
                        AreaSegment(frame: GridFrame(
                            origin: GridPoint(x: 0, y: 0),
                            size: GridSize(width: axis.gridColumns / 2, height: axis.gridRows)
                        ))
                    ])
                ),
                keyboardShortcut: CommandShortcutFeature(available: true, enabled: false, shortcut: nil),
                visibleInMenuBar: CommandFeature(available: true, enabled: true)
            )
        case .divider:
            created = CommandSpec(
                axis: axis,
                category: .divider,
                visibleInMenuBar: CommandFeature(available: true, enabled: true)
            )
        }

        if axis == .horizontal {
            preferences.horizontalCommands.append(created)
        } else {
            preferences.verticalCommands.append(created)
        }
        preferences.saveCommands()
        delegate?.preferencesDidChange()
        if !created.isDivider {
            selection = .command(created.id)
        }
        objectWillChange.send()
        return created
    }

    func canMove(_ command: CommandSpec, by offset: Int) -> Bool {
        let list = commands(for: command.axis)
        guard let index = list.firstIndex(where: { $0.id == command.id }) else { return false }
        return list.indices.contains(index + offset)
    }

    func moveCommand(_ command: CommandSpec, by offset: Int) {
        if let index = preferences.horizontalCommands.firstIndex(where: { $0.id == command.id }) {
            let dest = index + offset
            guard preferences.horizontalCommands.indices.contains(dest) else { return }
            preferences.horizontalCommands.swapAt(index, dest)
        } else if let index = preferences.verticalCommands.firstIndex(where: { $0.id == command.id }) {
            let dest = index + offset
            guard preferences.verticalCommands.indices.contains(dest) else { return }
            preferences.verticalCommands.swapAt(index, dest)
        } else {
            return
        }
        preferences.saveCommands()
        delegate?.preferencesDidChange()
        objectWillChange.send()
    }

    func moveCommands(in axis: CommandAxis, fromOffsets: IndexSet, toOffset: Int) {
        guard searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if axis == .horizontal {
            preferences.horizontalCommands.move(fromOffsets: fromOffsets, toOffset: toOffset)
        } else {
            preferences.verticalCommands.move(fromOffsets: fromOffsets, toOffset: toOffset)
        }
        preferences.saveCommands()
        delegate?.preferencesDidChange()
        objectWillChange.send()
    }

    func toggleMenuBarVisibility(for command: CommandSpec) {
        guard let current = allCommands.first(where: { $0.id == command.id }) else { return }
        var updated = current
        var feature = updated.visibleInMenuBar ?? CommandFeature()
        feature.enabled.toggle()
        updated.visibleInMenuBar = feature
        updateCommand(updated)
    }

    func setMenuBarVisibility(_ visible: Bool, for command: CommandSpec) {
        guard let current = allCommands.first(where: { $0.id == command.id }) else { return }
        var updated = current
        var feature = updated.visibleInMenuBar ?? CommandFeature()
        guard feature.enabled != visible else { return }
        feature.enabled = visible
        updated.visibleInMenuBar = feature
        updateCommand(updated)
    }

    func requestDeleteCommand(_ command: CommandSpec) {
        guard command.isRemovable || command.isDivider else {
            NSLog("Special command cannot be deleted.")
            return
        }
        if preferences.hideRemoveCommandDialog {
            performDeleteCommand(command)
            return
        }
        ModalSheet.removeCommand(
            isDivider: command.isDivider,
            onRemove: { [weak self] in self?.performDeleteCommand(command) },
            onDontAsk: { [weak self] in
                self?.preferences.hideRemoveCommandDialog = true
                self?.performDeleteCommand(command)
            }
        ).present(in: parentWindow)
    }

    func performDeleteCommand(_ command: CommandSpec) {
        let wasSelected = (selectedCommand?.id == command.id)
        preferences.horizontalCommands.removeAll { $0.id == command.id }
        preferences.verticalCommands.removeAll { $0.id == command.id }
        preferences.saveCommands()
        delegate?.preferencesDidChange()
        if wasSelected {
            if let next = allCommands.first(where: { !$0.isDivider }) {
                selection = .command(next.id)
            } else {
                selection = .preferences
            }
        }
        objectWillChange.send()
    }

    func requestRemoveSegment(at index: Int, for command: CommandSpec) {
        guard let current = allCommands.first(where: { $0.id == command.id }),
              let segments = current.targetArea?.area?.segments,
              segments.indices.contains(index) else { return }

        let removeAction = { [weak self] in
            guard let self,
                  let latest = self.allCommands.first(where: { $0.id == command.id }),
                  var segs = latest.targetArea?.area?.segments,
                  segs.indices.contains(index) else { return }
            segs.remove(at: index)
            var updated = latest
            var feature = updated.targetArea ?? CommandFeature()
            feature.area = CommandArea(segments: segs)
            updated.targetArea = feature
            self.updateCommand(updated)
        }

        if preferences.hideRemoveSegmentDialog {
            removeAction()
            return
        }

        ModalSheet.removeSegment(
            onRemove: removeAction,
            onDontAsk: { [weak self] in
                self?.preferences.hideRemoveSegmentDialog = true
                removeAction()
            }
        ).present(in: parentWindow)
    }

    func bundledDefault(for command: CommandSpec) -> CommandSpec? {
        CommandDefaults.bundled(axis: command.axis).first { $0.id == command.id }
    }

    func canRestoreCommandDefault(_ command: CommandSpec) -> Bool {
        guard let bundled = bundledDefault(for: command) else { return false }
        return bundled != command
    }

    func restoreCommandDefault(_ command: CommandSpec) {
        guard let bundled = bundledDefault(for: command) else { return }
        shortcutTakenCommandID = nil
        isRecordingShortcut = false
        updateCommand(bundled)
    }

    // MARK: Shortcuts

    func beginShortcutRecording() {
        guard let command = selectedCommand,
              command.keyboardShortcut?.enabled == true else { return }
        shortcutTakenCommandID = nil
        isRecordingShortcut = true
    }

    func cancelShortcutRecording() {
        isRecordingShortcut = false
    }

    func setShortcutEnabled(_ enabled: Bool, for command: CommandSpec) {
        guard let current = allCommands.first(where: { $0.id == command.id }) else { return }
        var updated = current
        var feature = updated.keyboardShortcut ?? CommandShortcutFeature()
        guard feature.enabled != enabled else { return }
        feature.enabled = enabled
        updated.keyboardShortcut = feature
        shortcutTakenCommandID = nil
        if !enabled {
            isRecordingShortcut = false
        }
        updateCommand(updated)
        if enabled && feature.shortcut == nil {
            isRecordingShortcut = true
        }
    }

    func isShortcutTaken(_ spec: KeyboardShortcutSpec, excluding command: CommandSpec) -> Bool {
        commands(for: command.axis).contains { other in
            other.id != command.id
                && other.keyboardShortcut?.enabled == true
                && other.keyboardShortcut?.shortcut == spec
        }
    }

    @discardableResult
    func recordShortcut(_ spec: KeyboardShortcutSpec?, for command: CommandSpec) -> Bool {
        guard let current = allCommands.first(where: { $0.id == command.id }) else { return false }
        if let spec, isShortcutTaken(spec, excluding: current) {
            isRecordingShortcut = false
            shortcutTakenCommandID = current.id
            return false
        }
        shortcutTakenCommandID = nil
        isRecordingShortcut = false
        var updated = current
        var feature = updated.keyboardShortcut ?? CommandShortcutFeature()
        feature.shortcut = spec
        feature.enabled = (spec != nil)
        updated.keyboardShortcut = feature
        updateCommand(updated)
        return true
    }

    func canRestoreDefaultShortcut(for command: CommandSpec) -> Bool {
        guard let bundled = bundledDefault(for: command) else { return false }
        return bundled.keyboardShortcut != command.keyboardShortcut
    }

    func restoreDefaultShortcut(for command: CommandSpec) {
        guard let bundled = bundledDefault(for: command),
              let defaultFeature = bundled.keyboardShortcut else { return }
        if let spec = defaultFeature.shortcut, isShortcutTaken(spec, excluding: command) {
            shortcutTakenCommandID = command.id
            return
        }
        shortcutTakenCommandID = nil
        isRecordingShortcut = false
        var updated = command
        updated.keyboardShortcut = defaultFeature
        updateCommand(updated)
    }

    // MARK: Enlarged Grid Editor

    func openEnlargedGridEditor() {
        guard let command = selectedCommand, !command.isDivider, !command.isSpecial else { return }
        if let existing = enlargedEditorController {
            existing.update(command: command, preset: preset(for: command))
            existing.showWindow(nil)
            existing.window?.makeKeyAndOrderFront(nil)
            return
        }
        let controller = EnlargedGridWindowController(command: command, preset: preset(for: command))
        enlargedEditorController = controller
        controller.onChange = { [weak self] updated in
            self?.updateCommand(updated)
        }
        controller.onPresetChange = { [weak self] selected in
            guard let self, let active = self.selectedCommand else { return }
            self.setPreset(selected, for: active)
        }
        controller.onReset = { [weak self] in
            guard let self, let active = self.selectedCommand,
                  let bundled = self.bundledDefault(for: active) else { return }
            var updated = active
            updated.targetArea = bundled.targetArea
            self.updateCommand(updated)
        }
        controller.onRemoveSegment = { [weak self] index in
            guard let self, let active = self.selectedCommand else { return }
            self.requestRemoveSegment(at: index, for: active)
        }
        controller.onClose = { [weak self] in
            self?.enlargedEditorController = nil
        }
        if let parentWindow {
            controller.followLifetime(of: parentWindow)
        }
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    func closeEnlargedGridEditor() {
        enlargedEditorController?.close()
        enlargedEditorController = nil
    }

    // MARK: Preferences & Defaults

    func setBoolPreference(_ value: Bool, for key: PreferenceKey) {
        preferences.setValue(value, for: key)
        delegate?.preferencesDidChange()
        objectWillChange.send()
    }

    func toggleAutoCenterOnFocus() {
        setBoolPreference(!preferences.autoCenterOnFocus, for: .autoCenterOnFocus)
    }

    func setPaddingAroundWindows(_ value: Double) {
        let clamped = max(0, min(40, value.rounded()))
        preferences.paddingAroundWindows = clamped
        delegate?.preferencesDidChange()
        objectWillChange.send()
    }

    func iCloudSubtitleText() -> String {
        let base = Localization.string("preferences:content.section.iCloud.item.preferencesSync.subtitle")
        let lastSync = UserDefaults(suiteName: Preferences.activeSuiteName)?
            .double(forKey: PreferenceKey.lastPreferenceSync.rawValue) ?? 0
        if lastSync > 0, Foggles.isEnabled("lastSyncTimestamp") {
            let stamp = DateFormatter.localizedString(
                from: Date(timeIntervalSince1970: lastSync),
                dateStyle: .short,
                timeStyle: .short
            )
            return base + Localization.format("preferences:content.section.iCloud.item.preferencesSync.lastSync", stamp)
        }
        return base
    }

    func performReset(_ scope: Preferences.ResetScope) {
        delegate?.resetDefaults(scope)
        syncStageGridWithSelection()
        objectWillChange.send()
    }

    func presentRestoreDefaultsSheet() {
        let alert = NSAlert()
        alert.messageText = Localization.string("preferences:content.section.defaults.sheet.reset.title")
        alert.informativeText = Localization.string("preferences:content.section.defaults.sheet.reset.subtitle")
        alert.alertStyle = .warning
        alert.addButton(withTitle: Localization.string("preferences:content.section.defaults.sheet.reset.option.all"))
        alert.addButton(withTitle: Localization.string("preferences:content.section.defaults.sheet.reset.option.commands"))
        alert.addButton(withTitle: Localization.string("preferences:content.section.defaults.sheet.reset.option.preferences"))
        alert.addButton(withTitle: Localization.string("core:sheet:button.cancel"))

        let handler: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self else { return }
            switch response {
            case .alertFirstButtonReturn:
                self.performReset(.all)
            case .alertSecondButtonReturn:
                self.performReset(.commands)
            case .alertThirdButtonReturn:
                self.performReset(.preferences)
            default:
                break
            }
        }

        if let parentWindow {
            alert.beginSheetModal(for: parentWindow, completionHandler: handler)
        } else {
            handler(alert.runModal())
        }
    }
}

// MARK: - Root NavigationSplitView

struct FrameLitRootView: View {
    @ObservedObject var viewModel: SettingsViewModel
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency

    private var reduceTransparency: Bool {
        systemReduceTransparency || viewModel.reduceTransparencyOverride
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebarView
                .navigationSplitViewColumnWidth(min: 236, ideal: 258, max: 300)
        } detail: {
            detailView
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 800, minHeight: 560)
        .containerBackground(
            reduceTransparency
                ? AnyShapeStyle(Color(nsColor: .windowBackgroundColor))
                : AnyShapeStyle(.thinMaterial),
            for: .window
        )
    }

    // MARK: Floating Liquid Glass Sidebar

    private var sidebarView: some View {
        let horizontalItems = viewModel.filteredCommands(for: .horizontal)
        let verticalItems = viewModel.filteredCommands(for: .vertical)
        let isSearching = !viewModel.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return ScrollViewReader { proxy in
        List(selection: $viewModel.selection) {
            if isSearching && !viewModel.hasAnySearchMatch {
                Section {
                    Label(Localization.string("redesign:commands.searchEmpty"), systemImage: "magnifyingglass")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .selectionDisabled(true)
                }
            } else {
                if !horizontalItems.isEmpty || !isSearching {
                    Section(Localization.string("sidebar:section.horizontal")) {
                        if isSearching {
                            ForEach(horizontalItems) { command in
                                sidebarItemRow(for: command)
                            }
                        } else {
                            ForEach(horizontalItems) { command in
                                sidebarItemRow(for: command)
                            }
                            .onMove { offsets, destination in
                                viewModel.moveCommands(in: .horizontal, fromOffsets: offsets, toOffset: destination)
                            }
                        }
                    }
                }

                if !verticalItems.isEmpty || !isSearching {
                    Section(Localization.string("sidebar:section.vertical")) {
                        if isSearching {
                            ForEach(verticalItems) { command in
                                sidebarItemRow(for: command)
                            }
                        } else {
                            ForEach(verticalItems) { command in
                                sidebarItemRow(for: command)
                            }
                            .onMove { offsets, destination in
                                viewModel.moveCommands(in: .vertical, fromOffsets: offsets, toOffset: destination)
                            }
                        }
                    }
                }
            }

            Section(Localization.string("sidebar:section.system")) {
                Label(Localization.string("sidebar:item.preferences"), systemImage: "slider.horizontal.3")
                    .tag(SettingsSidebarSelection.preferences)
                    .id(SettingsSidebarSelection.preferences)
                Label(Localization.string("sidebar:item.about"), systemImage: "info.circle")
                    .tag(SettingsSidebarSelection.about)
                    .id(SettingsSidebarSelection.about)
            }
        }
        .listStyle(.sidebar)
        .searchable(
            text: $viewModel.searchQuery,
            placement: .sidebar,
            prompt: Text(Localization.string("redesign:commands.search"))
        )
        .safeAreaInset(edge: .bottom, spacing: 0) {
            SidebarAttributionFooter(reduceTransparency: reduceTransparency)
        }
        .onChange(of: viewModel.selection) { _, target in
            guard let target else { return }
            proxy.scrollTo(target, anchor: nil)
        }
        }
    }

    @ViewBuilder
    private func sidebarItemRow(for command: CommandSpec) -> some View {
        if command.isDivider {
            HStack(spacing: 8) {
                Rectangle()
                    .fill(Color.primary.opacity(0.14))
                    .frame(height: 1)
                Text(Localization.string("command:content:title.divider"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.tertiary)
                Rectangle()
                    .fill(Color.primary.opacity(0.14))
                    .frame(height: 1)
            }
            .padding(.vertical, 2)
            .selectionDisabled(true)
            .contextMenu {
                commandContextMenu(for: command)
            }
        } else {
            SidebarCommandRow(command: command)
                .tag(SettingsSidebarSelection.command(command.id))
                .id(SettingsSidebarSelection.command(command.id))
                .contextMenu {
                    commandContextMenu(for: command)
                }
        }
    }

    @ViewBuilder
    private func commandContextMenu(for command: CommandSpec) -> some View {
        Button {
            viewModel.moveCommand(command, by: -1)
        } label: {
            Label(Localization.string("command:list:section.row.move.up.title"), systemImage: "arrow.up")
        }
        .disabled(!viewModel.canMove(command, by: -1))

        Button {
            viewModel.moveCommand(command, by: 1)
        } label: {
            Label(Localization.string("command:list:section.row.move.down.title"), systemImage: "arrow.down")
        }
        .disabled(!viewModel.canMove(command, by: 1))

        if !command.isDivider {
            Divider()
            Button {
                viewModel.toggleMenuBarVisibility(for: command)
            } label: {
                Label(
                    Localization.string("command:content.visibleInMenuBar.title"),
                    systemImage: (command.visibleInMenuBar?.enabled ?? true) ? "checkmark" : "menubar.rectangle"
                )
            }
        }

        Divider()

        Button {
            viewModel.addCommand(kind: .command, to: command.axis)
        } label: {
            Label(Localization.string("toolbar:newCommand"), systemImage: "plus.rectangle.on.rectangle")
        }

        Button {
            viewModel.addCommand(kind: .divider, to: command.axis)
        } label: {
            Label(Localization.string("toolbar:newDivider"), systemImage: "minus")
        }

        Divider()

        Button(role: .destructive) {
            viewModel.requestDeleteCommand(command)
        } label: {
            Label(Localization.string("command:list:section.delete.sheet.primary.title"), systemImage: "trash")
        }
        .disabled(!(command.isRemovable || command.isDivider))
    }

    @ViewBuilder
    private var autoCenterToolbarButton: some View {
        if viewModel.preferences.autoCenterOnFocus {
            Button {
                viewModel.toggleAutoCenterOnFocus()
            } label: {
                Label(Localization.string("toolbar:autoCenterOnFocus"),
                      systemImage: "rectangle.center.inset.filled")
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(.glassProminent)
            .help(Localization.string("preferences:content.section.behavior.item.autoCenterOnFocus.subtitle"))
            .accessibilityIdentifier("toolbar.autoCenterOnFocus")
        } else {
            Button {
                viewModel.toggleAutoCenterOnFocus()
            } label: {
                Label(Localization.string("toolbar:autoCenterOnFocus"),
                      systemImage: "viewfinder")
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(.glass)
            .help(Localization.string("preferences:content.section.behavior.item.autoCenterOnFocus.subtitle"))
            .accessibilityIdentifier("toolbar.autoCenterOnFocus")
        }
    }

    // MARK: Detail Pane & Liquid Glass Toolbar

    @ViewBuilder
    private var detailView: some View {
        switch viewModel.selection {
        case .preferences:
            PreferencesGlassView(viewModel: viewModel)
                .navigationTitle(Localization.string("sidebar:item.preferences"))
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        autoCenterToolbarButton
                    }
                }
        case .about:
            ScrollView {
                AboutGlassView(compact: false)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
                    .padding(.horizontal, 28)
            }
            .navigationTitle(Localization.string("sidebar:item.about"))
        case .command, .none:
            if let command = viewModel.selectedCommand {
                CommandDetailGlassView(
                    viewModel: viewModel,
                    command: command,
                    reduceTransparency: reduceTransparency
                )
                .navigationTitle(Localization.string("settings:content.title.commands"))
                .toolbar {
                    ToolbarItemGroup(placement: .primaryAction) {
                        autoCenterToolbarButton

                        Button {
                            viewModel.openEnlargedGridEditor()
                        } label: {
                            Label(Localization.string("toolbar:enlargeGrid"),
                                  systemImage: "arrow.up.left.and.arrow.down.right")
                        }
                        .buttonStyle(.glass)
                        .disabled(command.isSpecial)

                        Button {
                            viewModel.restoreCommandDefault(command)
                        } label: {
                            Label(Localization.string("toolbar:restoreDefault"),
                                  systemImage: "arrow.counterclockwise")
                        }
                        .buttonStyle(.glass)
                        .disabled(!viewModel.canRestoreCommandDefault(command))

                        Menu {
                            Button {
                                viewModel.addCommand(kind: .command, to: command.axis)
                            } label: {
                                Label(Localization.string("toolbar:newCommand"),
                                      systemImage: "plus.rectangle.on.rectangle")
                            }
                            Button {
                                viewModel.addCommand(kind: .divider, to: command.axis)
                            } label: {
                                Label(Localization.string("toolbar:newDivider"),
                                      systemImage: "minus")
                            }
                        } label: {
                            Label(Localization.string("toolbar:newCommand"), systemImage: "plus")
                        }
                        .buttonStyle(.glass)
                    }
                }
            } else {
                PreferencesGlassView(viewModel: viewModel)
                    .navigationTitle(Localization.string("sidebar:item.preferences"))
            }
        }
    }
}

// MARK: - Sidebar Row & Footer

private struct SidebarCommandRow: View {
    let command: CommandSpec

    var body: some View {
        HStack(spacing: 8) {
            CommandLayoutMiniGlyph(command: command)
                .frame(width: 18, height: 14)

            Text(command.displayName)
                .font(.system(size: 13))
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 4)

            if command.keyboardShortcut?.enabled == true,
               let shortcut = command.keyboardShortcut?.shortcut {
                Text(ShortcutFieldView.describe(shortcut))
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Color.primary.opacity(0.075), in: Capsule())
            }
        }
        .padding(.vertical, 1)
    }
}

private struct CommandLayoutMiniGlyph: View {
    let command: CommandSpec

    private var specialSymbol: String {
        switch command.specialType {
        case .center: return "viewfinder"
        case .restore: return "arrow.uturn.backward.square"
        case .stayOnTop: return "pin"
        case .settings: return "slider.horizontal.3"
        default: return "macwindow"
        }
    }

    var body: some View {
        if command.isSpecial {
            Image(systemName: specialSymbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
        } else {
            Canvas { context, size in
                let outer = CGRect(origin: .zero, size: size).insetBy(dx: 0.6, dy: 0.6)
                let borderPath = Path(roundedRect: outer, cornerRadius: 2.5)
                context.stroke(borderPath, with: .color(.secondary.opacity(0.55)), lineWidth: 1.0)

                if let segment = command.targetArea?.area?.segments.first {
                    let frame = segment.frame
                    let res = frame.resolution(for: command.axis)
                    guard res.columns > 0, res.rows > 0 else { return }
                    let inner = outer.insetBy(dx: 1.4, dy: 1.4)
                    let rx = inner.minX + inner.width * CGFloat(frame.origin.x) / CGFloat(res.columns)
                    let ry = inner.minY + inner.height * CGFloat(frame.origin.y) / CGFloat(res.rows)
                    let rw = max(2, inner.width * CGFloat(frame.size.width) / CGFloat(res.columns))
                    let rh = max(2, inner.height * CGFloat(frame.size.height) / CGFloat(res.rows))
                    let fillRect = CGRect(x: rx, y: ry, width: rw, height: rh)
                    context.fill(Path(roundedRect: fillRect, cornerRadius: 1.2),
                                 with: .color(.accentColor.opacity(0.85)))
                }
            }
        }
    }
}

private struct SidebarAttributionFooter: View {
    let reduceTransparency: Bool

    var body: some View {
        VStack(spacing: 0) {
            Divider()
                .opacity(0.45)
            HStack(spacing: 4) {
                Text("FrameLit v\(AboutLinks.shortVersionString())")
                    .foregroundStyle(.tertiary)
                Text("·")
                    .foregroundStyle(.quaternary)
                Button("@xxkingstuggle") {
                    NSWorkspace.shared.open(AboutLinks.githubURL)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(AboutLinks.githubURL.absoluteString)
                .accessibilityIdentifier("settings.sidebar.author")
                Text("·")
                    .foregroundStyle(.quaternary)
                Button("myzjx.com") {
                    NSWorkspace.shared.open(AboutLinks.websiteURL)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(AboutLinks.websiteURL.absoluteString)
                .accessibilityIdentifier("settings.sidebar.website")
            }
            .font(.system(size: 10.5, weight: .medium))
            .lineLimit(1)
            .minimumScaleFactor(0.88)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
        .background(
            reduceTransparency
                ? AnyShapeStyle(Color(nsColor: .windowBackgroundColor))
                : AnyShapeStyle(.bar)
        )
    }
}

// MARK: - Command & Coordinate Grid Detail Page

struct CommandDetailGlassView: View {
    @ObservedObject var viewModel: SettingsViewModel
    let command: CommandSpec
    let reduceTransparency: Bool

    @State private var draftTitle: String = ""
    @State private var isEditingTitle: Bool = false
    @FocusState private var titleFocused: Bool

    private var activeFrame: GridFrame? {
        viewModel.previewFrame ?? command.targetArea?.area?.segments.first?.frame
    }

    var body: some View {
        VStack(spacing: 0) {
            gridStageCard
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 2)

            Form {
                Section(Localization.string("command:content.section.behavior")) {
                    Toggle(
                        Localization.string("command:content.enableShortcut.title"),
                        isOn: Binding(
                            get: { command.keyboardShortcut?.enabled ?? false },
                            set: { viewModel.setShortcutEnabled($0, for: command) }
                        )
                    )
                    .disabled(!(command.keyboardShortcut?.available ?? true))

                    GlassShortcutRecorderRow(
                        viewModel: viewModel,
                        command: command,
                        reduceTransparency: reduceTransparency
                    )

                    Toggle(
                        Localization.string("command:content.visibleInMenuBar.title"),
                        isOn: Binding(
                            get: { command.visibleInMenuBar?.enabled ?? true },
                            set: { viewModel.setMenuBarVisibility($0, for: command) }
                        )
                    )
                    .disabled(!(command.visibleInMenuBar?.available ?? true))
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
        .onAppear {
            draftTitle = command.displayName
            isEditingTitle = false
        }
        .onChange(of: command.id) { _, _ in
            draftTitle = command.displayName
            titleFocused = false
            isEditingTitle = false
        }
        .onChange(of: titleFocused) { _, focused in
            if !focused {
                isEditingTitle = false
            }
        }
        .onChange(of: command.displayName) { _, updated in
            if !titleFocused && draftTitle != updated {
                draftTitle = updated
            }
        }
    }

    private var gridStageCard: some View {
        let presets = GridPreset.presets(for: command.axis)
        let currentPreset = viewModel.preset(for: command)
        let axisTitle = Localization.string("command:list:section.axis.title.\(command.axis.rawValue)")
        let readoutText = GridReadout.stageCapsuleText(for: activeFrame, axis: command.axis)

        return GlassEffectContainer(spacing: 12) {
            VStack(spacing: 12) {
                // Stage Header: Editable command title + Axis capsule + Live proportion/origin capsule
                HStack(spacing: 8) {
                    if isEditingTitle {
                        TextField(
                            Localization.string("command:list:section:row.textField.placeholder"),
                            text: $draftTitle
                        )
                        .textFieldStyle(.plain)
                        .font(.system(size: 19, weight: .bold))
                        .focused($titleFocused)
                        .onChange(of: draftTitle) { _, newValue in
                            viewModel.renameCommand(command, to: newValue)
                        }
                        .onSubmit {
                            viewModel.renameCommand(command, to: draftTitle)
                            titleFocused = false
                            isEditingTitle = false
                        }
                        .accessibilityIdentifier("command.editor.name")
                        .frame(minWidth: 80, maxWidth: 260, alignment: .leading)
                    } else {
                        Button {
                            draftTitle = command.displayName
                            isEditingTitle = true
                            titleFocused = true
                        } label: {
                            HStack(spacing: 6) {
                                Text(command.displayName)
                                    .font(.system(size: 19, weight: .bold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Image(systemName: "pencil")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(.tertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("command.editor.name")
                    }

                    Spacer(minLength: 6)

                    Text(axisTitle)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .modifier(LiquidGlassPillModifier(reduceTransparency: reduceTransparency))

                    if !command.isSpecial {
                        Text(readoutText)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 3)
                            .modifier(LiquidGlassPillModifier(reduceTransparency: reduceTransparency))
                    }
                }

                // Stage Center: Interactive AreaGridView or Special Command Stage
                if command.isSpecial {
                    VStack(spacing: 10) {
                        Image(systemName: specialStageIcon)
                            .font(.system(size: 36, weight: .light))
                            .foregroundStyle(Color.accentColor)
                        Text(Localization.string("command:stage.special.subtitle"))
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 184)
                    .background(Color.primary.opacity(0.035),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else {
                    VStack(spacing: 5) {
                        // Subtle frosted macOS menu bar indicator
                        HStack(spacing: 5) {
                            Circle()
                                .fill(Color.primary.opacity(0.32))
                                .frame(width: 4.5, height: 4.5)
                            Capsule()
                                .fill(Color.primary.opacity(0.18))
                                .frame(width: 24, height: 2.5)
                            Capsule()
                                .fill(Color.primary.opacity(0.12))
                                .frame(width: 16, height: 2.5)
                            Spacer()
                            HStack(spacing: 4) {
                                ForEach(0..<3, id: \.self) { _ in
                                    Capsule()
                                        .fill(Color.primary.opacity(0.16))
                                        .frame(width: 7, height: 2.5)
                                }
                            }
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 14)
                        .background(Color.primary.opacity(0.04),
                                    in: RoundedRectangle(cornerRadius: 5, style: .continuous))

                        StageAreaGridRepresentable(grid: viewModel.stageGridView, command: command, preset: currentPreset)
                            .frame(maxWidth: .infinity)
                            .frame(height: 186)

                        // Subtle frosted Dock pill indicator
                        HStack(spacing: 4) {
                            ForEach(0..<6, id: \.self) { index in
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill(index == 0 ? Color.accentColor.opacity(0.75) : Color.primary.opacity(0.15))
                                    .frame(width: 11, height: 9)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.045), in: Capsule())
                    }

                    // Stage Bottom: Hint + Segmented Grid Density Picker
                    HStack(spacing: 12) {
                        Text(Localization.string("redesign:target.hint"))
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)

                        Spacer(minLength: 8)

                        Picker(
                            Localization.string("command:stage.density"),
                            selection: Binding(
                                get: { currentPreset },
                                set: { viewModel.setPreset($0, for: command) }
                            )
                        ) {
                            ForEach(presets, id: \.self) { preset in
                                Text(preset.title.replacingOccurrences(of: " × ", with: "×"))
                                    .tag(preset)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(maxWidth: 320)
                    }
                }
            }
            .padding(16)
            .modifier(LiquidGlassCardModifier(cornerRadius: 20, reduceTransparency: reduceTransparency))
        }
    }

    private var specialStageIcon: String {
        switch command.specialType {
        case .center: return "viewfinder"
        case .restore: return "arrow.uturn.backward.square"
        case .stayOnTop: return "pin.circle"
        case .settings: return "slider.horizontal.3"
        default: return "macwindow"
        }
    }
}

private struct StageAreaGridRepresentable: NSViewRepresentable {
    let grid: AreaGridView
    let command: CommandSpec
    let preset: GridPreset

    func makeNSView(context: Context) -> NSView {
        let host = NSView()
        host.translatesAutoresizingMaskIntoConstraints = false
        attachGridIfNeeded(to: host)
        return host
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        attachGridIfNeeded(to: nsView)
        if grid.preset != preset {
            grid.preset = preset
        }
        grid.needsDisplay = true
    }

    private func attachGridIfNeeded(to host: NSView) {
        guard grid.superview !== host else { return }
        grid.removeFromSuperview()
        grid.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            grid.topAnchor.constraint(equalTo: host.topAnchor),
            grid.bottomAnchor.constraint(equalTo: host.bottomAnchor),
        ])
    }
}

// MARK: - Liquid Glass Keycap Shortcut Recorder

private struct GlassShortcutRecorderRow: View {
    @ObservedObject var viewModel: SettingsViewModel
    let command: CommandSpec
    let reduceTransparency: Bool

    private var isEnabled: Bool {
        command.keyboardShortcut?.enabled ?? false
    }

    private var currentShortcut: KeyboardShortcutSpec? {
        command.keyboardShortcut?.shortcut
    }

    private var hasConflictWarning: Bool {
        viewModel.shortcutTakenCommandID == command.id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            LabeledContent(Localization.string("command:content.keyboardShortcut.title")) {
                HStack(spacing: 8) {
                    Button {
                        if isEnabled {
                            viewModel.beginShortcutRecording()
                        } else {
                            viewModel.setShortcutEnabled(true, for: command)
                            viewModel.beginShortcutRecording()
                        }
                    } label: {
                        recorderContent
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("shortcut.recorder")

                    if isEnabled, currentShortcut != nil, !viewModel.isRecordingShortcut {
                        Button {
                            viewModel.recordShortcut(nil, for: command)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 14))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help(Localization.string("shortcuts:field.button.clear.tooltip"))
                        .accessibilityIdentifier("shortcut.clear")
                    }

                    if viewModel.canRestoreDefaultShortcut(for: command) {
                        Button {
                            viewModel.restoreDefaultShortcut(for: command)
                        } label: {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                        .help(Localization.string("command:content.shortcut.restoreDefault"))
                        .accessibilityIdentifier("shortcut.restoreDefault")
                    }
                }
            }

            if hasConflictWarning {
                Label(Localization.string("shortcuts:field.title.error.taken"),
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .background(
            ShortcutEventMonitorRepresentable(
                isRecording: viewModel.isRecordingShortcut,
                onCapture: { spec in
                    _ = viewModel.recordShortcut(spec, for: command)
                },
                onClear: {
                    _ = viewModel.recordShortcut(nil, for: command)
                },
                onCancel: {
                    viewModel.cancelShortcutRecording()
                }
            )
            .frame(width: 0, height: 0)
        )
    }

    @ViewBuilder
    private var recorderContent: some View {
        if viewModel.isRecordingShortcut {
            Text(Localization.string("shortcuts:field.title.edit"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .modifier(GlassKeycapSurfaceModifier(reduceTransparency: reduceTransparency, highlighted: true))
        } else if let shortcut = currentShortcut {
            let tokens = ShortcutFieldView.keyCapTokens(for: shortcut)
            GlassEffectContainer(spacing: 5) {
                HStack(spacing: 5) {
                    ForEach(Array(tokens.enumerated()), id: \.offset) { _, token in
                        Text(token)
                            .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(isEnabled ? .primary : .tertiary)
                            .frame(minWidth: 26, minHeight: 26)
                            .padding(.horizontal, token.count > 1 ? 6 : 3)
                            .modifier(GlassKeycapSurfaceModifier(reduceTransparency: reduceTransparency, highlighted: false))
                    }
                }
            }
        } else {
            Text(Localization.string("shortcuts:field.title.view"))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isEnabled ? .secondary : .tertiary)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .modifier(GlassKeycapSurfaceModifier(reduceTransparency: reduceTransparency, highlighted: false))
        }
    }
}

private struct GlassKeycapSurfaceModifier: ViewModifier {
    let reduceTransparency: Bool
    let highlighted: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        if reduceTransparency {
            content
                .background(Color(nsColor: .controlBackgroundColor), in: shape)
                .overlay(
                    shape.strokeBorder(
                        highlighted ? Color.accentColor : Color.primary.opacity(0.16),
                        lineWidth: highlighted ? 1.25 : 0.75
                    )
                )
        } else {
            content
                .glassEffect(.regular, in: shape)
                .overlay(
                    shape.strokeBorder(
                        highlighted ? Color.accentColor.opacity(0.85) : Color.clear,
                        lineWidth: highlighted ? 1.25 : 0
                    )
                )
        }
    }
}

private struct ShortcutEventMonitorRepresentable: NSViewRepresentable {
    let isRecording: Bool
    let onCapture: (KeyboardShortcutSpec) -> Void
    let onClear: () -> Void
    let onCancel: () -> Void

    final class Coordinator {
        var monitor: Any?
        var onCapture: (KeyboardShortcutSpec) -> Void
        var onClear: () -> Void
        var onCancel: () -> Void

        init(onCapture: @escaping (KeyboardShortcutSpec) -> Void,
             onClear: @escaping () -> Void,
             onCancel: @escaping () -> Void) {
            self.onCapture = onCapture
            self.onClear = onClear
            self.onCancel = onCancel
        }

        func setMonitoring(_ active: Bool) {
            if active {
                guard monitor == nil else { return }
                monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
                    guard let self else { return event }
                    if event.keyCode == 53 { // Escape
                        self.onCancel()
                        return nil
                    }
                    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                    let carbon = CarbonModifiers.from(flags: flags)
                    if carbon == 0 && (event.keyCode == 51 || event.keyCode == 117) {
                        self.onClear()
                        return nil
                    }
                    guard carbon != 0 else { return nil }
                    let spec = KeyboardShortcutSpec(carbonKeyCode: Int(event.keyCode), carbonModifiers: carbon)
                    self.onCapture(spec)
                    return nil
                }
            } else if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        deinit {
            setMonitoring(false)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onCapture: onCapture, onClear: onClear, onCancel: onCancel)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.setMonitoring(isRecording)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onCapture = onCapture
        context.coordinator.onClear = onClear
        context.coordinator.onCancel = onCancel
        context.coordinator.setMonitoring(isRecording)
    }
}

// MARK: - 100% Native Grouped Preferences Form

struct PreferencesGlassView: View {
    @ObservedObject var viewModel: SettingsViewModel

    var body: some View {
        Form {
            // Section 1: General
            Section(Localization.string("preferences:content.section.general.title")) {
                Toggle(
                    Localization.string("preferences:content.section.general.item.launchAtLogin.title"),
                    isOn: Binding(
                        get: { viewModel.preferences.launchAtLogin },
                        set: { viewModel.setBoolPreference($0, for: .launchAtLogin) }
                    )
                )

                Toggle(
                    Localization.string("preferences:content.section.general.item.hideDockIcon.title"),
                    isOn: Binding(
                        get: { viewModel.preferences.hideDockIcon },
                        set: { viewModel.setBoolPreference($0, for: .hideDockIcon) }
                    )
                )

                Toggle(isOn: Binding(
                    get: { viewModel.preferences.hideMenuBarIcon },
                    set: { viewModel.setBoolPreference($0, for: .hideMenuBarIcon) }
                )) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(Localization.string("preferences:content.section.general.item.hideMenuBarIcon.title"))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(Localization.string("preferences:content.section.general.item.hideMenuBarIcon.subtitle"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            // Section 2: Window Behavior
            Section(Localization.string("preferences:section.windowBehavior.title")) {
                Toggle(isOn: Binding(
                    get: { viewModel.preferences.autoCenterOnFocus },
                    set: { viewModel.setBoolPreference($0, for: .autoCenterOnFocus) }
                )) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(Localization.string("preferences:content.section.behavior.item.autoCenterOnFocus.title"))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(Localization.string("preferences:content.section.behavior.item.autoCenterOnFocus.subtitle"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            // Section 3: Window Spacing & Safe Area
            Section(Localization.string("preferences:section.spacingAndSafeArea.title")) {
                Stepper(
                    value: Binding(
                        get: { viewModel.preferences.paddingAroundWindows },
                        set: { viewModel.setPaddingAroundWindows($0) }
                    ),
                    in: 0...40,
                    step: 1
                ) {
                    HStack {
                        Text(Localization.string("preferences:content.section.spacing.item.paddingAroundWindows.title"))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Text("\(Int(viewModel.preferences.paddingAroundWindows)) pt")
                            .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle(isOn: Binding(
                    get: { viewModel.preferences.fitTightlyToScreenEdges },
                    set: { viewModel.setBoolPreference($0, for: .fitTightlyToScreenEdges) }
                )) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(Localization.string("preferences:content.section.spacing.item.fitTightlyToScreenEdges.title"))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(Localization.string("preferences:content.section.spacing.item.fitTightlyToScreenEdges.subtitle"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Toggle(isOn: Binding(
                    get: { viewModel.preferences.avoidDockAndMenuBar },
                    set: { viewModel.setBoolPreference($0, for: .avoidDockAndMenuBar) }
                )) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(Localization.string("preferences:content.section.spacing.item.avoidDockAndMenuBar.title"))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(Localization.string("preferences:content.section.spacing.item.avoidDockAndMenuBar.subtitle"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            // Section 3: iCloud Sync
            Section(Localization.string("preferences:section.iCloudSync.title")) {
                Toggle(isOn: Binding(
                    get: { viewModel.preferences.preferencesSync },
                    set: { viewModel.setBoolPreference($0, for: .preferencesSync) }
                )) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(Localization.string("preferences:content.section.iCloud.item.preferencesSync.title"))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(viewModel.iCloudSubtitleText())
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            // Section 4: Defaults
            Section(Localization.string("preferences:content.section.defaults.title")) {
                HStack(alignment: .center, spacing: 16) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(Localization.string("preferences:content.section.defaults.sheet.reset.title"))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(Localization.string("preferences:section.defaults.subtitle"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 12)
                    Button {
                        viewModel.presentRestoreDefaultsSheet()
                    } label: {
                        Label(Localization.string("preferences:content.section.defaults.button.reset"),
                              systemImage: "arrow.counterclockwise")
                    }
                    .buttonStyle(.glass)
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}
