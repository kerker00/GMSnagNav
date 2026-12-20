#if os(macOS)
  import AppKit
  import Foundation
  import SwiftUI
  import Testing

  @testable import GMSnagNav

  /// Drives the AppKit coordinator with a real, window-less `NSOutlineView`.
  @MainActor
  @Suite struct OutlineCoordinatorTests {
    /// Mutable state standing in for the host's `@State`.
    final class Host {
      var roots = sampleRoots
      var expansion: Set<String> = []
      var single: String?
      var multiple: Set<String> = []
      var isSelectable: (TestItem) -> Bool = { _ in true }
      var primaryAction: ((Set<String>) -> Void)?
      var deleteAction: ((Set<String>) -> Void)?
      var appearance = OutlineAppearance()
      var canDrag: ((TestItem) -> Bool)?
      var isPinned: ((TestItem) -> Bool)?
      var canReorder: ((TestItem) -> Bool)?
      var canMoveHierarchy: ((TestItem) -> Bool)?
      var actionTree: (@MainActor () -> OutlineTree<TestItem>)?
      var hierarchyKeyboardShortcuts = true
      var layoutDirection: LayoutDirection?
      var drop: OutlineDropHandler<String>?
      var springLoading = SpringLoadingBehavior.automatic
      var reportedDuplicates: [Set<String>] = []
      var typeSelectText: ((TestItem) -> String?)?
      var sectionTitle: ((TestItem) -> String?)?
      var renaming: String?
      /// Called with every write to the renaming binding.
      var renamingChanged: ((String?) -> Void)?
      var canRename: ((TestItem) -> Bool)?
      var revealsSelection = true
      var navigation: OutlineNavigationRequest<String>?
      var navigationResults: [OutlineNavigationResult] = []
      var contextMenu: ((Set<String>) -> AnyView)?
      var contextMenuItems: (@MainActor (Set<String>) -> [OutlineMenuItem])?
      var dragEvents: [OutlineDragEvent<String>] = []
      var dragPreview: (([String]) -> AnyView?)?
    }

    let host = Host()
    let outlineView = SnagOutlineView()
    let coordinator = OutlineCoordinator<TestItem, Text>()

    init() {
      let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("column"))
      outlineView.addTableColumn(column)
      outlineView.outlineTableColumn = column
      coordinator.attach(to: outlineView)
    }

    private func update(multipleSelection: Bool = false) {
      let host = host
      var behavior = OutlineBehavior<TestItem>()
      behavior.isSelectable = host.isSelectable
      behavior.primaryAction = host.primaryAction
      behavior.deleteAction = host.deleteAction
      behavior.canDrag = host.canDrag
      behavior.isPinned = host.isPinned
      behavior.canReorder = host.canReorder
      behavior.canMoveHierarchy = host.canMoveHierarchy
      behavior.actionTree = host.actionTree
      behavior.hierarchyKeyboardShortcuts = host.hierarchyKeyboardShortcuts
      behavior.drop = host.drop
      behavior.duplicateIDs = { host.reportedDuplicates.append($0) }
      behavior.dragEvents = { host.dragEvents.append($0) }
      behavior.dragPreview = host.dragPreview
      behavior.typeSelectText = host.typeSelectText
      behavior.sectionTitle = host.sectionTitle
      behavior.revealsSelection = host.revealsSelection
      behavior.navigation = OutlineNavigationHandler(
        request: Binding(get: { host.navigation }, set: { host.navigation = $0 }),
        onCompletion: { _, result in host.navigationResults.append(result) })
      behavior.contextMenu = host.contextMenu
      if let items = host.contextMenuItems {
        // As `outlineContextMenuItems(_:)` sets them.
        behavior.contextMenuItems = items
        behavior.contextMenu = { ids in AnyView(OutlineMenuItemsView(items: items(ids))) }
      }
      if let canRename = host.canRename {
        behavior.renaming = OutlineRenameHandler(
          renaming: Binding(
            get: { host.renaming },
            set: {
              host.renaming = $0
              host.renamingChanged?($0)
            }),
          canRename: canRename, onRename: { _, _ in })
      }
      let selection: OutlineSelection<String> =
        multipleSelection
        ? .multiple(Binding(get: { host.multiple }, set: { host.multiple = $0 }))
        : .single(Binding(get: { host.single }, set: { host.single = $0 }))
      coordinator.update(
        with: AppKitOutlineRenderer(
          tree: OutlineTree(host.roots, children: \.children),
          selection: selection,
          expansion: Binding(get: { host.expansion }, set: { host.expansion = $0 }),
          behavior: behavior,
          appearance: host.appearance,
          springLoading: host.springLoading,
          rowContent: { Text($0.id) }), layoutDirection: host.layoutDirection)
    }

    private var visibleIDs: [String] {
      (0..<outlineView.numberOfRows).compactMap {
        (outlineView.item(atRow: $0) as? NodeBox<String>)?.id
      }
    }

    @Test func explicitRevealOpensAncestorsAndCanRepeatWithoutChangingSelection() async {
      let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 320, height: 480), styleMask: [],
        backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.contentView = outlineView
      defer { window.close() }
      host.single = "a2x"
      host.revealsSelection = false
      host.navigation = .reveal("a2x")
      update()
      await coordinator.navigationSettled()
      #expect(host.expansion == ["a", "a2"])
      #expect(visibleIDs.contains("a2x"))
      #expect(host.single == "a2x")
      #expect(host.navigationResults == [.completed])
      host.expansion = []
      update()
      host.navigation = .reveal("a2x")
      update()
      await coordinator.navigationSettled()
      #expect(host.expansion == ["a", "a2"])
      #expect(host.navigationResults == [.completed, .completed])
    }

    @Test func explicitRevealWithoutSelectionCanShowAnUnselectableRow() async {
      let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 320, height: 480), styleMask: [],
        backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.contentView = outlineView
      defer { window.close() }
      host.isSelectable = { _ in false }
      host.navigation = .reveal("a2")
      update()
      await coordinator.navigationSettled()
      #expect(host.single == nil)
      #expect(outlineView.selectedRowIndexes.isEmpty)
      #expect(host.expansion == ["a"])
      #expect(visibleIDs.contains("a2"))
      #expect(host.navigationResults == [.completed])
    }

    @Test func navigationUsesTheLatestTreeAndReportsMissingElements() async {
      host.navigation = .reveal("a2x")
      update()
      host.roots = [.leaf("c")]
      update()
      await coordinator.navigationSettled()
      #expect(host.navigationResults == [.elementNotFound])
      #expect(host.expansion.isEmpty)
      #expect(host.navigation == nil)
    }

    @Test func supersedingSelectionCancelsPendingAutomaticExpansion() async {
      host.single = "a2x"
      update()
      host.single = "c"
      update()
      await coordinator.selectionRevealSettled()
      #expect(host.expansion.isEmpty)
      #expect(host.single == "c")
    }

    @Test func detachingCancelsPendingAutomaticExpansion() async {
      host.single = "a2x"
      update()
      coordinator.detach()
      await Task { @MainActor in }.value
      #expect(host.expansion.isEmpty)
    }

    @Test func explicitNavigationTakesPrecedenceOverAutomaticSelectionReveal() async {
      let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 320, height: 480), styleMask: [],
        backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.contentView = outlineView
      defer { window.close() }
      host.single = "a2x"
      host.navigation = .reveal("b")
      update()
      await coordinator.navigationSettled()
      update()
      #expect(host.expansion.isEmpty)
      #expect(host.single == "a2x")
      #expect(host.navigationResults == [.completed])
    }

    @Test func focusRequestTransfersFromDetailAndPreservesSelection() async throws {
      let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 640, height: 480), styleMask: [],
        backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      defer { window.close() }
      let root = try #require(window.contentView)
      outlineView.frame = CGRect(x: 0, y: 0, width: 320, height: 480)
      root.addSubview(outlineView)
      let field = NSTextField(string: "Detail")
      root.addSubview(field)
      host.single = "c"
      update()
      #expect(window.makeFirstResponder(field))
      host.navigation = .focus()
      update()
      await coordinator.navigationSettled()
      #expect(window.firstResponder === outlineView)
      #expect(host.single == "c")
      #expect(host.expansion.isEmpty)
      #expect(host.navigationResults == [.completed])
    }

    @Test func navigationPreservesInlineRenameAndReportsFocusFailure() async {
      let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 320, height: 480), styleMask: [],
        backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.contentView = outlineView
      defer { window.close() }
      host.canRename = { _ in true }
      host.renaming = "c"
      host.navigation = .reveal("a2x", focus: true)
      update()
      await coordinator.navigationSettled()
      #expect(host.expansion == ["a", "a2"])
      #expect(host.renaming == "c")
      #expect(host.navigationResults == [.focusUnavailable])
    }

    @Test func detachedOutlineReportsUnavailableWithoutExpanding() async {
      host.navigation = .reveal("a2x")
      update()
      await coordinator.navigationSettled()
      #expect(host.navigationResults == [.outlineUnavailable])
      #expect(host.expansion.isEmpty)
    }

    @Test func commandOptionArrowsReorderAndKeepTheSameSelection() throws {
      host.canReorder = { _ in true }
      host.single = "b"
      host.drop = OutlineDropHandler(
        validate: { _ in .accept(.move) },
        perform: { [host] proposal, _ in
          guard let id = proposal.draggedIDs.first,
            let source = host.roots.firstIndex(where: { $0.id == id }),
            let destination = proposal.insertionIndexAfterRemoval
          else { return false }
          let item = host.roots.remove(at: source)
          host.roots.insert(item, at: destination)
          return true
        })
      update()
      let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 320, height: 480),
        styleMask: [.titled], backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      defer { window.close() }
      window.contentView = outlineView
      #expect(window.makeFirstResponder(outlineView))
      let down = try #require(
        NSEvent.keyEvent(
          with: .keyDown, location: .zero,
          modifierFlags: [.command, .option], timestamp: 0, windowNumber: window.windowNumber,
          context: nil, characters: "\u{F701}", charactersIgnoringModifiers: "\u{F701}",
          isARepeat: false, keyCode: 125))
      #expect(window.performKeyEquivalent(with: down))
      #expect(host.roots.map(\.id) == ["a", "c", "b"])
      update()
      #expect(host.single == "b")
      #expect(visibleIDs == ["a", "c", "b"])
      #expect(window.firstResponder === outlineView)
      #expect(!coordinator.canReorder("b", direction: .down))
      let field = NSTextField(string: "Editing")
      outlineView.addSubview(field)
      #expect(window.makeFirstResponder(field))
      var called = false
      outlineView.onReorder = { _ in
        called = true
        return true
      }
      #expect(!outlineView.performKeyEquivalent(with: down))
      #expect(!called)
    }

    @Test func hierarchyEligibilityUsesTheSnapshotButExecutionReadsTheLiveTree() {
      host.canMoveHierarchy = { _ in true }
      host.single = "c"
      var reads = 0
      var performed = false
      host.actionTree = { [host] in
        reads += 1
        return OutlineTree(host.roots, children: \.children)
      }
      host.drop = OutlineDropHandler(
        validate: { _ in .accept(.move) },
        perform: { _, _ in
          performed = true
          return true
        })
      update()
      #expect(coordinator.canMoveHierarchy("c", direction: .indent))
      #expect(reads == 0)
      // The renderer still shows an empty container; the current host model no longer has one.
      host.roots[1] = .leaf("b")
      #expect(!coordinator.moveHierarchy("c", direction: .indent))
      #expect(reads == 1)
      #expect(!performed)
    }

    @Test func hierarchyKeysMoveRevealAndKeepFocusWithTheSameSelection() async throws {
      host.canMoveHierarchy = { _ in true }
      host.single = "c"
      host.expansion = ["a", "a2"]
      host.drop = OutlineDropHandler(
        validate: { _ in .accept(.move) },
        perform: { [host] proposal, _ in
          if proposal.target.parent == "b" {
            host.roots.removeLast()
            host.roots[1].children = [.leaf("c")]
          } else {
            host.roots[1].children = []
            host.roots.append(.leaf("c"))
          }
          return true
        })
      update()
      let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 320, height: 480), styleMask: [.titled],
        backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      defer { window.close() }
      window.contentView = outlineView
      #expect(window.makeFirstResponder(outlineView))
      let right = try #require(
        NSEvent.keyEvent(
          with: .keyDown, location: .zero, modifierFlags: [.command, .option], timestamp: 0,
          windowNumber: window.windowNumber, context: nil, characters: "\u{F703}",
          charactersIgnoringModifiers: "\u{F703}", isARepeat: false, keyCode: 124))
      #expect(window.performKeyEquivalent(with: right))
      update()
      await coordinator.hierarchySettled()
      #expect(host.single == "c")
      #expect(host.expansion == ["a", "a2", "b"])
      #expect(visibleIDs.last == "c")
      #expect(window.firstResponder === outlineView)
      #expect(coordinator.moveHierarchy("c", direction: .outdent))
      update()
      await coordinator.hierarchySettled()
      #expect(host.roots.last?.id == "c")
      #expect(host.single == "c")
      // A host-enforced RTL environment reverses the physical key.
      host.layoutDirection = .rightToLeft
      update()
      let left = try #require(
        NSEvent.keyEvent(
          with: .keyDown, location: .zero, modifierFlags: [.command, .option], timestamp: 0,
          windowNumber: window.windowNumber, context: nil, characters: "\u{F702}",
          charactersIgnoringModifiers: "\u{F702}", isARepeat: false, keyCode: 123))
      #expect(window.performKeyEquivalent(with: left))
      #expect(host.roots[1].children?.map(\.id) == ["c"])
      coordinator.detach()
      #expect(!coordinator.moveHierarchy("c", direction: .outdent))
    }

    @Test func hierarchyShortcutsPreserveEditorsAndRejectHiddenMultipleSelection() throws {
      host.canMoveHierarchy = { _ in true }
      var performed = false
      host.drop = OutlineDropHandler(
        validate: { _ in .accept(.move) },
        perform: { _, _ in
          performed = true
          return true
        })
      host.multiple = ["c", "a1"]
      update(multipleSelection: true)
      #expect(coordinator.handleHierarchyShortcut(.indent))
      #expect(!performed)
      host.hierarchyKeyboardShortcuts = false
      update(multipleSelection: true)
      #expect(!coordinator.handleHierarchyShortcut(.indent))
      // AX still targets its own row and does not replace the selection.
      #expect(coordinator.canMoveHierarchy("c", direction: .indent))
      #expect(coordinator.moveHierarchy("c", direction: .indent))
      #expect(host.multiple == ["c", "a1"])
      let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 320, height: 480), styleMask: [.titled],
        backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      defer { window.close() }
      window.contentView = outlineView
      let field = NSTextField(string: "Editing")
      outlineView.addSubview(field)
      #expect(window.makeFirstResponder(field))
      var intercepted = false
      outlineView.onHierarchyMove = { _ in
        intercepted = true
        return true
      }
      let key = try #require(
        NSEvent.keyEvent(
          with: .keyDown, location: .zero, modifierFlags: [.command, .option], timestamp: 0,
          windowNumber: window.windowNumber, context: nil, characters: "\u{F703}",
          charactersIgnoringModifiers: "\u{F703}", isARepeat: false, keyCode: 124))
      _ = outlineView.performKeyEquivalent(with: key)
      #expect(!intercepted)
    }

    @Test func hierarchyFailureAndAnInterveningSelectionLeaveExpansionAlone() async {
      host.canMoveHierarchy = { _ in true }
      host.single = "c"
      host.drop = OutlineDropHandler(validate: { _ in .accept(.move) }, perform: { _, _ in false })
      update()
      #expect(!coordinator.moveHierarchy("c", direction: .indent))
      #expect(host.expansion.isEmpty)
      host.drop = OutlineDropHandler(
        validate: { _ in .accept(.move) },
        perform: { [host] _, _ in
          host.roots.removeLast()
          host.roots[1].children = [.leaf("c")]
          return true
        })
      update()
      #expect(coordinator.moveHierarchy("c", direction: .indent))
      host.single = "b"
      update()
      await coordinator.hierarchySettled()
      #expect(!host.expansion.contains("b"))
      #expect(host.single == "b")
    }

    private func pressArrow(right: Bool) {
      let key = right ? "\u{F703}" : "\u{F702}"
      let event = NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [.numericPad, .function], timestamp: 0,
        windowNumber: 0, context: nil, characters: key, charactersIgnoringModifiers: key,
        isARepeat: false, keyCode: right ? 124 : 123)
      if let event { outlineView.keyDown(with: event) }
    }

    @Test func horizontalArrowsEnterAContainerAndReturnToItsParent() {
      host.expansion = ["a", "a2"]
      host.single = "a"
      update()
      pressArrow(right: true)
      #expect(host.single == "a1")
      pressArrow(right: true)
      #expect(host.single == "a1")
      pressArrow(right: false)
      #expect(host.single == "a")
      // An expanded container collapses first; AppKit handles that.
      host.single = "a2"
      update()
      #expect(!coordinator.handleHorizontalArrow(forward: false))
      host.expansion = ["a"]
      update()
      #expect(coordinator.handleHorizontalArrow(forward: false))
      #expect(host.single == "a")
      // A collapsed container doesn't move; AppKit expands it.
      host.expansion = []
      update()
      #expect(!coordinator.handleHorizontalArrow(forward: true))
      #expect(host.single == "a")
    }

    @Test func horizontalArrowsSkipUnselectableTargetsAndFollowRightToLeft() {
      host.isSelectable = { $0.id != "a" }
      host.expansion = ["a"]
      host.single = "a1"
      update()
      #expect(!coordinator.handleHorizontalArrow(forward: false))
      #expect(host.single == "a1")
      host.isSelectable = { _ in true }
      outlineView.userInterfaceLayoutDirection = .rightToLeft
      update()
      pressArrow(right: true)
      #expect(host.single == "a")
      pressArrow(right: false)
      #expect(host.single == "a1")
    }

    @Test func reorderCommandsIgnoreMultipleAndHiddenSelections() {
      host.canReorder = { _ in true }
      var performed = false
      host.drop = OutlineDropHandler(
        validate: { _ in .accept(.move) },
        perform: { _, _ in
          performed = true
          return true
        })
      host.multiple = ["b", "c"]
      update(multipleSelection: true)
      #expect(!coordinator.reorderSelection(.up))
      host.single = "a2"
      update()
      #expect(!coordinator.reorderSelection(.up))
      #expect(!performed)
    }

    @Test func unavailableReorderShortcutsDoNotFallThroughToNativeNavigation() throws {
      host.canReorder = { _ in false }
      host.single = "b"
      host.drop = OutlineDropHandler(
        validate: { _ in .accept(.move) },
        perform: { _, _ in
          Issue.record("Disabled move performed")
          return true
        })
      update()
      let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 320, height: 480),
        styleMask: [.titled], backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      defer { window.close() }
      window.contentView = outlineView
      #expect(window.makeFirstResponder(outlineView))
      let up = try #require(
        NSEvent.keyEvent(
          with: .keyDown, location: .zero,
          modifierFlags: [.command, .option], timestamp: 0, windowNumber: window.windowNumber,
          context: nil, characters: "\u{F700}", charactersIgnoringModifiers: "\u{F700}",
          isARepeat: false, keyCode: 126))
      #expect(window.performKeyEquivalent(with: up))
      #expect(host.single == "b")
      #expect(visibleIDs == ["a", "b", "c"])
      host.canReorder = nil
      update()
      #expect(!outlineView.performKeyEquivalent(with: up))
    }

    private func item(_ id: String) -> Any? {
      (0..<outlineView.numberOfRows).lazy.compactMap { outlineView.item(atRow: $0) }
        .first { ($0 as? NodeBox<String>)?.id == id }
    }

    @Test func providesTheHostsTextForTypeSelect() {
      update()
      #expect(coordinator.typeSelectText(for: "c") == nil)

      host.typeSelectText = { $0.id.uppercased() }
      host.isSelectable = { $0.children == nil }
      update()
      #expect(coordinator.typeSelectText(for: "c") == "C")
      // Rows that cannot be selected are skipped, as are unknown elements.
      #expect(coordinator.typeSelectText(for: "a") == nil)
      #expect(coordinator.typeSelectText(for: "missing") == nil)
      #expect(
        coordinator.outlineView(outlineView, typeSelectStringFor: nil, item: item("c")!) == "C")
    }

    @Test func reportsRepeatedIdentifiersOncePerChange() {
      update()
      #expect(host.reportedDuplicates.isEmpty)

      host.roots = sampleRoots + [.leaf("a1")]
      update()
      update()
      #expect(host.reportedDuplicates == [["a1"]])
      #expect(visibleIDs == ["a", "b", "c"])

      host.roots = sampleRoots + [.leaf("a1"), .leaf("c")]
      update()
      #expect(host.reportedDuplicates == [["a1"], ["a1", "c"]])
    }

    @Test func sectionHeadersKeepRoomForTheShowHideButton() throws {
      let row = NSView(frame: CGRect(x: 0, y: 0, width: 260, height: 24))
      let cell = HostingCellView()
      row.addSubview(cell)
      // Without the button, AppKit gives a header cell nearly the whole row.
      cell.frame = CGRect(x: 14, y: 0, width: 244, height: 24)
      cell.reservesShowHideButton = true
      cell.layoutSubtreeIfNeeded()
      #expect(abs(cell.convert(cell.hostingView.frame, to: row).maxX - (260 - 26)) < 0.5)

      // With the button showing, the cell shrinks; the content stays where it was.
      cell.frame = CGRect(x: 14, y: 0, width: 220, height: 24)
      cell.layoutSubtreeIfNeeded()
      #expect(abs(cell.convert(cell.hostingView.frame, to: row).maxX - (260 - 26)) < 0.5)

      cell.reservesShowHideButton = false
      cell.trailingInset = 8
      cell.layoutSubtreeIfNeeded()
      #expect(abs(cell.hostingView.frame.maxX - (cell.bounds.maxX - 8)) < 0.5)
    }

    @Test func laysOutCellsForTheStyleAndSectionHeaders() throws {
      host.sectionTitle = { $0.id == "a" ? "A" : nil }
      host.appearance.style = .sidebar
      update()
      let header = try #require(
        outlineView.view(atColumn: 0, row: 0, makeIfNecessary: true) as? HostingCellView)
      let row = try #require(
        outlineView.view(atColumn: 0, row: 1, makeIfNecessary: true) as? HostingCellView)
      #expect(header.reservesShowHideButton)
      #expect(!row.reservesShowHideButton)
      #expect(row.trailingInset == 0)

      host.appearance.style = .plain
      update()
      let plainHeader = try #require(
        outlineView.view(atColumn: 0, row: 0, makeIfNecessary: true) as? HostingCellView)
      let plainRow = try #require(
        outlineView.view(atColumn: 0, row: 1, makeIfNecessary: true) as? HostingCellView)
      #expect(!plainHeader.reservesShowHideButton)
      #expect(plainRow.trailingInset == 8)
    }

    @Test func namesSidebarsForAccessibility() {
      host.appearance.style = .automatic
      update()
      let sidebar = String(localized: "Sidebar", bundle: .module)
      #expect(outlineView.accessibilityLabel() == sidebar)
      host.appearance.style = .plain
      update()
      #expect(outlineView.accessibilityLabel()?.isEmpty ?? true)
      // The host's configuration names the outline its own way.
      host.appearance.style = .sidebar
      host.appearance.appKitConfiguration = { $0.setAccessibilityLabel("Projects") }
      update()
      #expect(outlineView.accessibilityLabel() == "Projects")
    }

    @Test func sizesRowTextLikeNativeSidebarRows() throws {
      let sizes: [(NSTableView.RowSizeStyle, CGFloat)] = [
        (.small, 11), (.medium, 13), (.large, 15),
      ]
      for (style, size) in sizes {
        outlineView.rowSizeStyle = style
        update()
        let cell = try #require(
          outlineView.view(atColumn: 0, row: 0, makeIfNecessary: true) as? HostingCellView)
        #expect(cell.fontSize == size)
      }
    }

    @Test func reindentsVisibleRowsWhenTheIndentationChanges() throws {
      host.expansion = ["a"]
      host.single = "a1"
      host.appearance.indentation = 14
      update()
      outlineView.frame = CGRect(x: 0, y: 0, width: 300, height: 400)
      outlineView.layoutSubtreeIfNeeded()
      let before = try #require(outlineView.view(atColumn: 0, row: 1, makeIfNecessary: true))
        .frame.minX

      host.appearance.indentation = 30
      update()
      outlineView.layoutSubtreeIfNeeded()
      let after = try #require(outlineView.view(atColumn: 0, row: 1, makeIfNecessary: true))
      #expect(after.frame.minX == before + 16)
      #expect(outlineView.selectedRowIndexes == [1])
    }

    @Test func reindentsDisclosureTrianglesAlongWithDataChanges() {
      host.expansion = ["a"]
      host.appearance.indentation = 14
      update()
      outlineView.frame = CGRect(x: 0, y: 0, width: 300, height: 400)
      outlineView.layoutSubtreeIfNeeded()
      // Row 2 is a2, an expandable child of a.
      func triangleX() -> CGFloat? {
        outlineView.rowView(atRow: 2, makeIfNecessary: false)?.subviews
          .first { $0.identifier == NSOutlineView.disclosureButtonIdentifier }?.frame.minX
      }
      let before = triangleX()

      host.appearance.indentation = 30
      host.roots.removeLast()
      update()
      outlineView.layoutSubtreeIfNeeded()
      #expect(before != nil)
      #expect(triangleX() == before.map { $0 + 16 })
      #expect(visibleIDs == ["a", "a1", "a2", "b"])
    }

    @Test func keepsTheIndentationWhenTheConfigurationChangesTheRowSize() {
      host.appearance.indentation = 30
      host.appearance.appKitConfiguration = { $0.rowSizeStyle = .large }
      update()
      #expect(outlineView.rowSizeStyle == .large)
      #expect(outlineView.indentationPerLevel == 30)
    }

    @Test func showsRootsCollapsedByDefault() {
      update()
      #expect(visibleIDs == ["a", "b", "c"])
    }

    @Test func appliesExpansionFromTheBinding() {
      host.expansion = ["a", "a2"]
      update()
      #expect(visibleIDs == ["a", "a1", "a2", "a2x", "b", "c"])

      host.expansion = ["a"]
      update()
      #expect(visibleIDs == ["a", "a1", "a2", "b", "c"])
    }

    @Test func writesUserExpansionIntoTheBinding() {
      update()
      outlineView.expandItem(item("a"))
      #expect(host.expansion == ["a"])

      outlineView.collapseItem(item("a"))
      #expect(host.expansion.isEmpty)
    }

    @Test func restoresChildExpansionWhenTheParentOpens() {
      // a2 is expanded while its parent is collapsed; opening a reveals a2 expanded.
      host.expansion = ["a2"]
      update()
      #expect(visibleIDs == ["a", "b", "c"])

      outlineView.expandItem(item("a"))
      #expect(visibleIDs == ["a", "a1", "a2", "a2x", "b", "c"])
      #expect(host.expansion == ["a", "a2"])
    }

    @Test func showsNoDisclosureForEmptyContainers() throws {
      update()
      let a = try #require(item("a"))
      let b = try #require(item("b"))
      #expect(!outlineView.isExpandable(b))
      #expect(outlineView.isExpandable(a))
    }

    @Test func appliesAndWritesSingleSelection() {
      host.single = "c"
      update()
      #expect(outlineView.selectedRow == 2)

      outlineView.selectRowIndexes([0], byExtendingSelection: false)
      #expect(host.single == "a")
    }

    @Test func appliesAndWritesMultipleSelection() {
      host.multiple = ["a", "c"]
      update(multipleSelection: true)
      #expect(outlineView.allowsMultipleSelection)
      #expect(outlineView.selectedRowIndexes == [0, 2])

      outlineView.selectRowIndexes([1, 2], byExtendingSelection: false)
      #expect(host.multiple == ["b", "c"])
    }

    @Test func clickingAnUnselectableRowKeepsTheSelection() {
      host.isSelectable = { $0.children == nil }
      host.single = "c"
      update()
      // Rows: a, b, c. Clicking the unselectable a proposes only its row.
      let proposed = coordinator.outlineView(
        outlineView, selectionIndexesForProposedSelection: [0])
      #expect(proposed == [2])
      // Clicking empty space still clears the selection.
      #expect(
        coordinator.outlineView(outlineView, selectionIndexesForProposedSelection: []).isEmpty)
    }

    @Test func clickingASectionHeaderKeepsTheSelection() {
      host.sectionTitle = { $0.id == "a" ? "A" : nil }
      host.single = "c"
      update()
      let proposed = coordinator.outlineView(
        outlineView, selectionIndexesForProposedSelection: [0])
      #expect(proposed == [2])
    }

    @Test func collapsingKeepsTheSelectionOfHiddenRows() {
      host.expansion = ["a"]
      host.single = "a1"
      update()
      outlineView.collapseItem(item("a"))
      #expect(outlineView.selectedRowIndexes.isEmpty)
      #expect(host.single == "a1")

      outlineView.expandItem(item("a"))
      #expect(outlineView.selectedRowIndexes == [outlineView.row(forItem: item("a1"))])
      #expect(host.single == "a1")
    }

    @Test func collapsingKeepsHiddenRowsInAMultipleSelection() {
      host.expansion = ["a"]
      host.multiple = ["a1", "c"]
      update(multipleSelection: true)
      outlineView.collapseItem(item("a"))
      #expect(host.multiple == ["a1", "c"])
      #expect(outlineView.selectedRowIndexes == [outlineView.row(forItem: item("c"))])

      // A selection the user makes afterwards replaces the hidden one.
      outlineView.selectRowIndexes([1], byExtendingSelection: false)
      #expect(host.multiple == ["b"])
    }

    @Test func showsSectionsAsUnselectableGroupRows() {
      host.sectionTitle = { $0.id == "a" ? "A" : nil }
      host.expansion = ["a"]
      update()
      #expect(coordinator.outlineView(outlineView, isGroupItem: item("a")!))
      #expect(!coordinator.outlineView(outlineView, isGroupItem: item("a1")!))
      // Rows: a, a1, a2, b, c.
      let proposed = coordinator.outlineView(
        outlineView, selectionIndexesForProposedSelection: [0, 1])
      #expect(proposed == [1])
    }

    @Test func renamesTheSelectedRowOnReturnLikeTheFinder() {
      var activated: Set<String>?
      host.primaryAction = { activated = $0 }
      host.canRename = { $0.id != "a" }
      host.single = "c"
      update()
      #expect(coordinator.handleReturn())
      #expect(host.renaming == "c")
      #expect(activated == nil)

      // Rows that cannot be renamed keep running the primary action.
      host.renaming = nil
      host.single = "a"
      update()
      #expect(coordinator.handleReturn())
      #expect(host.renaming == nil)
      #expect(activated == ["a"])
    }

    @Test(.timeLimit(.minutes(5))) func restartsAPendingRenameOnReturn() async {
      host.canRename = { _ in true }
      host.single = "c"
      host.renaming = "c"
      let (restarts, continuation) = AsyncStream<String>.makeStream()
      defer { continuation.finish() }
      host.renamingChanged = { if let id = $0 { continuation.yield(id) } }
      update()
      #expect(coordinator.handleReturn())
      #expect(host.renaming == nil)
      // Nothing happens until SwiftUI has shown the row without its text field.
      for _ in 0..<5 { await Task.yield() }
      #expect(host.renaming == nil)
      update()
      // Wait for the binding write itself rather than a deadline: on CI, other tests can keep
      // the main actor busy for longer than any short deadline.
      var iterator = restarts.makeAsyncIterator()
      #expect(await iterator.next() == "c")
      #expect(host.renaming == "c")
    }

    @Test func dropsARenameRestartWhenTheHostRenamesSomethingElse() async {
      host.canRename = { _ in true }
      host.single = "c"
      host.renaming = "c"
      update()
      #expect(coordinator.handleReturn())
      host.renaming = "a"
      update()
      for _ in 0..<5 { await Task.yield() }
      #expect(host.renaming == "a")
    }

    @Test func cancelsAQueuedRenameRestartAfterDetach() async {
      host.canRename = { _ in true }
      host.single = "c"
      host.renaming = "c"
      update()
      #expect(coordinator.handleReturn())
      update()
      coordinator.detach()
      // Both queued bodies run on the main actor, without a timer or a UI runner.
      await Task { @MainActor in }.value
      #expect(host.renaming == nil)
    }

    private enum RenameRestartInvalidation: CaseIterable {
      case removedTarget, withdrawnPermission, removedModifier, changedSelection
    }

    @Test func rechecksRenamePermissionWhenTheRestartExecutes() async {
      var allowed = true
      host.canRename = { _ in allowed }
      host.single = "c"
      host.renaming = "c"
      update()
      #expect(coordinator.handleReturn())
      update()
      allowed = false
      await coordinator.renameRestartSettled()
      #expect(host.renaming == nil)
      allowed = true
      update()
      await coordinator.renameRestartSettled()
      #expect(host.renaming == nil)
    }

    @Test func keepsANewRenameThatStartsAfterTheRestartWasQueued() async {
      host.canRename = { _ in true }
      host.single = "c"
      host.renaming = "c"
      update()
      #expect(coordinator.handleReturn())
      update()
      host.renaming = "a"
      await coordinator.renameRestartSettled()
      #expect(host.renaming == "a")
    }

    @Test func returnDoesNotStartAnEditorForAHiddenSelectedRow() {
      host.canRename = { _ in true }
      host.revealsSelection = false
      host.single = "a1"
      update()
      #expect(!visibleIDs.contains("a1"))
      #expect(!coordinator.handleReturn())
      #expect(host.renaming == nil)
      #expect(host.single == "a1")
    }

    @Test func collapsingTheTargetCancelsAQueuedRenameRestart() async {
      host.canRename = { _ in true }
      host.revealsSelection = false
      host.expansion = ["a"]
      host.single = "a1"
      host.renaming = "a1"
      update()
      #expect(coordinator.handleReturn())
      update()
      host.expansion = []
      update()
      await coordinator.renameRestartSettled()
      #expect(!visibleIDs.contains("a1"))
      #expect(host.renaming == nil)
      #expect(host.single == "a1")
    }

    @Test(arguments: RenameRestartInvalidation.allCases)
    private func cancelsAnIneligibleQueuedRenameRestart(
      _ reason: RenameRestartInvalidation
    ) async {
      host.canRename = { _ in true }
      host.single = "c"
      host.renaming = "c"
      update()
      #expect(coordinator.handleReturn())
      update()
      switch reason {
      case .removedTarget: host.roots.removeAll { $0.id == "c" }
      case .withdrawnPermission: host.canRename = { _ in false }
      case .removedModifier: host.canRename = nil
      case .changedSelection: host.single = "a"
      }
      update()
      await Task { @MainActor in }.value
      #expect(host.renaming == nil)
    }

    @Test func runsThePrimaryActionOnReturnForSeveralSelectedRows() {
      var activated: Set<String>?
      host.primaryAction = { activated = $0 }
      host.canRename = { _ in true }
      host.multiple = ["a", "c"]
      update(multipleSelection: true)
      #expect(coordinator.handleReturn())
      #expect(host.renaming == nil)
      #expect(activated == ["a", "c"])
    }

    /// Lets the tasks the coordinator scheduled for after an update run.
    private func settle() async {
      for _ in 0..<5 { await Task.yield() }
    }

    @Test func revealsElementsTheHostSelects() async {
      update()
      host.single = "a2x"
      update()
      await settle()
      #expect(host.expansion == ["a", "a2"])
      update()
      #expect(visibleIDs.contains("a2x"))
      #expect(outlineView.selectedRow == outlineView.row(forItem: item("a2x")))
    }

    @Test func leavesTheExpansionAloneWhenRevealingIsOff() async {
      host.revealsSelection = false
      update()
      host.single = "a2x"
      update()
      await settle()
      #expect(host.expansion.isEmpty)
    }

    @Test func doesNotRevealWhatTheUserSelects() async {
      host.expansion = ["a"]
      update()
      outlineView.selectRowIndexes([1], byExtendingSelection: false)
      #expect(host.single == "a1")
      // The user collapses the container while its child stays selected.
      host.expansion = []
      update()
      await settle()
      #expect(host.expansion.isEmpty)
    }

    @Test func filtersUnselectableRows() {
      host.isSelectable = { $0.children == nil }
      update()
      let proposed = coordinator.outlineView(
        outlineView, selectionIndexesForProposedSelection: [0, 2])
      #expect(proposed == [2])
    }

    private func pressReturn() {
      let event = NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
        context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false,
        keyCode: 36)
      if let event { outlineView.keyDown(with: event) }
    }

    @Test func runsPrimaryActionForTheSelectionOnReturn() {
      var activated: Set<String> = []
      host.primaryAction = { activated = $0 }
      host.single = "c"
      update()
      pressReturn()
      #expect(activated == ["c"])
    }

    @Test func ignoresReturnWithoutSelection() {
      var activated: Set<String>?
      host.primaryAction = { activated = $0 }
      update()
      pressReturn()
      #expect(activated == nil)
    }

    @Test(arguments: [("o", UInt16(31)), ("\u{F701}", UInt16(125))])
    func opensTheSelectionWithCommandWithoutRenaming(key: String, keyCode: UInt16) throws {
      var activated: Set<String>?
      host.primaryAction = { activated = $0 }
      host.canRename = { _ in true }
      host.single = "c"
      update()
      let event = try #require(
        NSEvent.keyEvent(
          with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
          windowNumber: 0, context: nil, characters: key, charactersIgnoringModifiers: key,
          isARepeat: false, keyCode: keyCode))
      outlineView.keyDown(with: event)
      #expect(activated == ["c"])
      #expect(host.renaming == nil)
    }

    @Test func primaryActionIgnoresASelectionFilteredOutOfTheTree() {
      var activated = false
      host.primaryAction = { _ in activated = true }
      host.single = "missing"
      update()
      #expect(!coordinator.handlePrimaryAction())
      #expect(!activated)
    }

    @Test func deleteKeyPassesTheSelectedRowsThatRemain() {
      var deleted: Set<String>?
      host.deleteAction = { deleted = $0 }
      host.multiple = ["a", "missing"]
      update(multipleSelection: true)
      #expect(coordinator.handleDelete())
      #expect(deleted == ["a"])
    }

    @Test func deleteKeyDoesNothingWithoutSelectionOrAction() {
      host.single = "a"
      update()
      #expect(!coordinator.handleDelete())
      var deleted = false
      host.deleteAction = { _ in deleted = true }
      host.single = nil
      update()
      #expect(!coordinator.handleDelete())
      #expect(!deleted)
    }

    @Test func actionsLeaveOutSelectedElementsThatWereRemoved() {
      var activated: Set<String>?
      host.primaryAction = { activated = $0 }
      host.multiple = ["a", "c"]
      update(multipleSelection: true)
      host.roots.removeLast()
      update(multipleSelection: true)
      #expect(host.multiple == ["a", "c"])

      #expect(coordinator.handlePrimaryAction())
      #expect(activated == ["a"])
      coordinator.handleDoubleClick(onRow: 0)
      #expect(activated == ["a"])
      #expect(coordinator.contextMenuIDs(forRow: 0) == ["a"])
    }

    @Test func commandKeyEquivalentRequiresTheOutlinesFocus() throws {
      var activated = 0
      host.primaryAction = { _ in activated += 1 }
      host.single = "c"
      update()
      let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 320, height: 480), styleMask: [.titled],
        backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      let scrollView = NSScrollView(frame: window.contentView!.bounds)
      scrollView.documentView = outlineView
      window.contentView = scrollView
      defer { window.close() }
      let commandO = try #require(
        NSEvent.keyEvent(
          with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
          windowNumber: window.windowNumber, context: nil, characters: "o",
          charactersIgnoringModifiers: "o", isARepeat: false, keyCode: 31))
      #expect(window.makeFirstResponder(outlineView))
      #expect(window.performKeyEquivalent(with: commandO))
      #expect(activated == 1)
      window.makeFirstResponder(nil)
      #expect(!outlineView.performKeyEquivalent(with: commandO))
      #expect(activated == 1)
    }

    @Test(arguments: [("o", UInt16(31)), ("\u{F701}", UInt16(125))])
    func commandKeyEquivalentHandlesHostedRowFocusButLeavesTextEditingAlone(
      key: String, keyCode: UInt16
    ) throws {
      var activated = 0
      host.primaryAction = { _ in activated += 1 }
      host.single = "c"
      update()
      let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 320, height: 480), styleMask: [.titled],
        backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.contentView = outlineView
      defer { window.close() }
      let row = NSHostingView(rootView: Text("Hosted row").focusable())
      row.frame = CGRect(x: 0, y: 0, width: 300, height: 30)
      outlineView.addSubview(row)
      window.contentView?.layoutSubtreeIfNeeded()
      let commandO = try #require(
        NSEvent.keyEvent(
          with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
          windowNumber: window.windowNumber, context: nil, characters: key,
          charactersIgnoringModifiers: key, isARepeat: false, keyCode: keyCode))
      #expect(window.makeFirstResponder(row))
      #expect(window.firstResponder === row)
      #expect(window.performKeyEquivalent(with: commandO))
      #expect(activated == 1)
      let field = NSTextField(string: "Rename")
      outlineView.addSubview(field)
      #expect(window.makeFirstResponder(field))
      #expect(!outlineView.performKeyEquivalent(with: commandO))
      #expect(activated == 1)
    }

    @Test func appliesStyleAndIndentation() {
      update()
      #expect(outlineView.style == .sourceList)
      #expect(outlineView.indentationPerLevel == OutlineAppearance.defaultIndentation)

      host.appearance.style = .plain
      host.appearance.indentation = 24
      update()
      #expect(outlineView.style == .plain)
      #expect(outlineView.indentationPerLevel == 24)
    }

    @Test func runsAppKitConfigurationAfterEveryUpdate() {
      var calls = 0
      host.appearance.appKitConfiguration = { outlineView in
        calls += 1
        outlineView.rowSizeStyle = .large
      }
      update()
      update()
      #expect(calls == 2)
      #expect(outlineView.rowSizeStyle == .large)
    }

    private func writer(for id: String) -> NSPasteboardWriting? {
      item(id).flatMap { coordinator.outlineView(outlineView, pasteboardWriterForItem: $0) }
    }

    @Test func startsNoDragsUnlessDraggingIsEnabled() {
      update()
      #expect(writer(for: "a") == nil)
    }

    @Test func dragsOnlyDraggableElements() {
      host.canDrag = { $0.id != "b" }
      update()
      #expect(writer(for: "a") != nil)
      #expect(writer(for: "b") == nil)
    }

    @Test func pinnedRowsProtectDragAndDropWithoutChangingSelectionOrExpansion() {
      host.canDrag = { _ in true }
      host.canReorder = { _ in true }
      host.isPinned = { ["a", "a1"].contains($0.id) }
      host.single = "a1"
      host.expansion = ["a"]
      var performed: OutlineDropProposal<String>?
      host.drop = acceptAll { proposal, _ in performed = proposal }
      update()
      #expect(writer(for: "a") == nil)
      #expect(writer(for: "a1") == nil)
      #expect(writer(for: "c") != nil)
      #expect(coordinator.performDrop(of: ["c"], onto: item("a"), childIndex: 0))
      #expect(performed?.target == .insert(into: "a", at: 1))
      #expect(host.single == "a1")
      #expect(host.expansion == ["a"])
      #expect(
        coordinator.resolveDrop(of: ["c"], onto: nil, childIndex: 0)?.proposal.target
          == .insert(into: nil, at: 1))
      // A new host policy must invalidate the earlier cached destination.
      host.isPinned = nil
      update()
      #expect(writer(for: "a") != nil)
      #expect(
        coordinator.resolveDrop(of: ["c"], onto: nil, childIndex: 0)?.proposal.target
          == .insert(into: nil, at: 0))
    }

    @Test func resolvesDraggedElementsFromTokensOnThePasteboard() {
      host.canDrag = { _ in true }
      update()
      let writers = ["c", "a"].compactMap { writer(for: $0) as? NSPasteboardItem }
      #expect(writers.count == 2)
      #expect(coordinator.draggedIDs(in: writers) == ["c", "a"])
    }

    @Test func ignoresForeignPasteboardContent() {
      update()
      let foreign = NSPasteboardItem()
      foreign.setString("not-a-token", forType: OutlineCoordinator<TestItem, Text>.draggedRowType)
      #expect(coordinator.draggedIDs(in: [foreign]).isEmpty)
    }

    private func acceptAll(
      recording performed: @escaping (OutlineDropProposal<String>, OutlineDropOperation) -> Void = {
        _, _ in
      }
    ) -> OutlineDropHandler<String> {
      OutlineDropHandler(
        validate: { $0.isDroppingIntoOwnSubtree ? .reject : .accept(.move) },
        perform: { proposal, operation in
          performed(proposal, operation)
          return true
        })
    }

    @Test func rejectsDropsWithoutAHandlerOrDraggedElements() {
      update()
      #expect(coordinator.resolveDrop(of: ["c"], onto: nil, childIndex: 0) == nil)

      host.drop = acceptAll()
      update()
      #expect(coordinator.resolveDrop(of: [], onto: nil, childIndex: 0) == nil)
      #expect(coordinator.resolveDrop(of: ["removed"], onto: nil, childIndex: 0) == nil)
    }

    @Test func mapsAppKitPositionsToDropTargets() {
      host.drop = acceptAll()
      host.expansion = ["a"]
      update()
      let onItem = NSOutlineViewDropOnItemIndex

      #expect(
        coordinator.resolveDrop(of: ["c"], onto: item("a"), childIndex: onItem)?.proposal.target
          == .onto("a"))
      #expect(
        coordinator.resolveDrop(of: ["c"], onto: item("a"), childIndex: 1)?.proposal.target
          == .insert(into: "a", at: 1))
      #expect(
        coordinator.resolveDrop(of: ["a1"], onto: nil, childIndex: 3)?.proposal.target
          == .insert(into: nil, at: 3))
      #expect(
        coordinator.resolveDrop(of: ["a1"], onto: nil, childIndex: onItem)?.proposal.target == .root
      )
    }

    @Test func appliesTheHostsValidation() {
      host.drop = acceptAll()
      update()
      // The default policy of the test handler rejects moving a into its own child.
      #expect(coordinator.resolveDrop(of: ["a"], onto: item("a"), childIndex: 0) == nil)
      #expect(
        coordinator.resolveDrop(of: ["c"], onto: item("a"), childIndex: 0)?.operation == .move)
    }

    @Test func asksTheHostOncePerPositionUntilTheDataChanges() {
      var validations = 0
      host.drop = OutlineDropHandler(
        validate: { _ in
          validations += 1
          return .accept(.move)
        }, perform: { _, _ in true })
      update()

      _ = coordinator.resolveDrop(of: ["c"], onto: item("a"), childIndex: 0)
      _ = coordinator.resolveDrop(of: ["c"], onto: item("a"), childIndex: 0)
      #expect(validations == 1)

      _ = coordinator.resolveDrop(of: ["c"], onto: item("a"), childIndex: 1)
      #expect(validations == 2)

      host.expansion = ["a"]
      update()
      _ = coordinator.resolveDrop(of: ["c"], onto: item("a"), childIndex: 0)
      #expect(validations == 3)
    }

    @Test func redirectsToValidTargetsOnly() {
      host.drop = OutlineDropHandler(
        validate: { _ in .redirect(to: .onto("b"), operation: .copy) }, perform: { _, _ in true })
      update()
      let redirected = coordinator.resolveDrop(of: ["c"], onto: nil, childIndex: 0)
      #expect(redirected?.proposal.target == .onto("b"))
      #expect(redirected?.operation == .copy)

      host.drop = OutlineDropHandler(
        validate: { _ in .redirect(to: .insert(into: "b", at: 5), operation: .move) },
        perform: { _, _ in true })
      update()
      #expect(coordinator.resolveDrop(of: ["c"], onto: nil, childIndex: 0) == nil)
    }

    @Test func performsCopiesWhenTheUserAsksForThem() {
      var performed: (OutlineDropProposal<String>, OutlineDropOperation)?
      host.drop = OutlineDropHandler(
        validate: { .accept($0.isCopyRequested ? .copy : .move) },
        perform: { proposal, operation in
          performed = (proposal, operation)
          return true
        })
      update()
      #expect(coordinator.performDrop(of: ["c"], onto: item("a"), childIndex: 0, copying: true))
      #expect(performed?.0.isCopyRequested == true)
      #expect(performed?.1 == .copy)
    }

    @Test func performsAcceptedDropsWithTheFinalProposal() {
      var performed: (OutlineDropProposal<String>, OutlineDropOperation)?
      host.drop = acceptAll { performed = ($0, $1) }
      update()
      // Moving a (root index 0) below c (root index 3) lands at index 2 after removal.
      #expect(coordinator.performDrop(of: ["a"], onto: nil, childIndex: 3))
      #expect(performed?.0.target == .insert(into: nil, at: 3))
      #expect(performed?.0.insertionIndexAfterRemoval == 2)
      #expect(performed?.1 == .move)

      performed = nil
      #expect(!coordinator.performDrop(of: ["a"], onto: item("a"), childIndex: 0))
      #expect(performed == nil)
    }

    /// Hovers over `id` during a drag and waits for spring-loading to react.
    private func hover(onto id: String?, childIndex: Int = NSOutlineViewDropOnItemIndex) async {
      coordinator.updateSpringLoading(hovering: id.flatMap(item), childIndex: childIndex)
      await coordinator.springLoadingSettled()
    }

    private func isExpanded(_ id: String) -> Bool {
      item(id).map(outlineView.isItemExpanded) ?? false
    }

    @Test func springLoadsCollapsedElementsWithoutChangingTheBinding() async {
      coordinator.springLoadingDelayOverride = .milliseconds(10)
      update()
      await hover(onto: "a")
      #expect(isExpanded("a"))
      #expect(host.expansion.isEmpty)

      // Resting inside the opened element keeps it open.
      await hover(onto: "a2")
      #expect(isExpanded("a") && isExpanded("a2"))
    }

    @Test func dropExpansionAndCacheFollowSpringLoading() async {
      coordinator.springLoadingDelayOverride = .milliseconds(10)
      var validations = 0
      host.drop = OutlineDropHandler(
        validate: { _ in
          validations += 1
          return .accept(.move)
        }, perform: { _, _ in true })
      update()
      #expect(
        coordinator.resolveDrop(of: ["c"], onto: item("a"), childIndex: -1)?
          .proposal.isTargetExpanded == false)
      await hover(onto: "a")
      #expect(isExpanded("a"))
      #expect(
        coordinator.resolveDrop(of: ["c"], onto: item("a"), childIndex: -1)?
          .proposal.isTargetExpanded == true)
      coordinator.endSpringLoading()
      #expect(!isExpanded("a"))
      #expect(
        coordinator.resolveDrop(of: ["c"], onto: item("a"), childIndex: -1)?
          .proposal.isTargetExpanded == false)
      #expect(validations == 3)
      #expect(host.expansion.isEmpty)
    }

    @Test func redirectedDropUsesTheSpringLoadedDestinationsExpansion() async {
      coordinator.springLoadingDelayOverride = .milliseconds(10)
      host.drop = OutlineDropHandler(
        validate: { _ in .redirect(to: .onto("a"), operation: .move) },
        perform: { _, _ in true })
      update()
      #expect(
        coordinator.resolveDrop(of: ["c"], onto: item("b"), childIndex: -1)?
          .proposal.isTargetExpanded == false)
      await hover(onto: "a")
      let resolved = coordinator.resolveDrop(of: ["c"], onto: item("b"), childIndex: -1)
      #expect(resolved?.proposal.target == .onto("a"))
      #expect(resolved?.proposal.isTargetExpanded == true)
      #expect(host.expansion.isEmpty)
    }

    @Test func closesSpringLoadedElementsWhenThePointerLeaves() async {
      coordinator.springLoadingDelayOverride = .milliseconds(10)
      update()
      await hover(onto: "a")
      await hover(onto: nil, childIndex: 1)
      #expect(!isExpanded("a"))
      #expect(host.expansion.isEmpty)
    }

    @Test func keepsSpringLoadedElementsTheHostExpandedAfterTheDrop() async {
      coordinator.springLoadingDelayOverride = .milliseconds(10)
      update()
      await hover(onto: "a")
      await hover(onto: "a2")
      host.expansion.insert("a")
      coordinator.endSpringLoading()
      #expect(isExpanded("a"))
      #expect(!isExpanded("a2"))
    }

    @Test func disablingSpringLoadingCancelsPendingHover() async {
      coordinator.springLoadingDelayOverride = .milliseconds(10)
      update()
      coordinator.updateSpringLoading(hovering: item("a"), childIndex: -1)
      host.springLoading = .disabled
      update()
      await coordinator.springLoadingSettled()
      #expect(!isExpanded("a"))
      #expect(host.expansion.isEmpty)
    }

    @Test func enablingSpringLoadingResumesAStationaryHover() async {
      coordinator.springLoadingDelayOverride = .milliseconds(10)
      host.springLoading = .disabled
      update()
      coordinator.updateSpringLoading(hovering: item("a"), childIndex: -1)
      host.springLoading = .enabled
      update()
      await coordinator.springLoadingSettled()
      #expect(isExpanded("a"))
      #expect(host.expansion.isEmpty)
    }

    @Test(arguments: [false, true])
    func disablingSpringLoadingRestoresHostOwnedExpansion(keepOpen: Bool) async {
      coordinator.springLoadingDelayOverride = .milliseconds(10)
      update()
      await hover(onto: "a")
      if keepOpen { host.expansion.insert("a") }
      host.springLoading = .disabled
      update()
      #expect(isExpanded("a") == keepOpen)
      #expect(host.expansion == (keepOpen ? ["a"] : []))
    }

    @Test func aSystemPreferenceChangeCancelsThePendingOpen() async throws {
      let name = "GMSnagNavTests.Hover.\(UUID())"
      let defaults = try #require(UserDefaults(suiteName: name))
      defer { defaults.removePersistentDomain(forName: name) }
      coordinator.systemDefaults = defaults
      defaults.set(true, forKey: "com.apple.springing.enabled")
      defaults.set(0.01, forKey: "com.apple.springing.delay")
      update()
      coordinator.updateSpringLoading(hovering: item("a"), childIndex: -1)
      defaults.set(false, forKey: "com.apple.springing.enabled")
      await coordinator.springLoadingSettled()
      #expect(!isExpanded("a"))
    }

    @Test func doesNotSpringLoadWhenDisabled() async {
      coordinator.springLoadingDelayOverride = .milliseconds(10)
      host.springLoading = .disabled
      update()
      await hover(onto: "a")
      #expect(!isExpanded("a"))
    }

    @Test func detachingCancelsAPendingOpen() async {
      coordinator.springLoadingDelayOverride = .milliseconds(10)
      update()
      coordinator.updateSpringLoading(hovering: item("a"), childIndex: -1)
      coordinator.detach()
      await coordinator.springLoadingSettled()
      #expect(!isExpanded("a"))
      #expect(host.expansion.isEmpty)
    }

    /// Tells the outline that the drag left it, as AppKit does when the pointer moves away.
    private func leaveOutline() {
      outlineView.draggingExited(nil)
    }

    @Test func leavingTheOutlineCancelsAPendingOpen() async {
      coordinator.springLoadingDelayOverride = .milliseconds(10)
      update()
      coordinator.updateSpringLoading(hovering: item("a"), childIndex: -1)
      leaveOutline()
      await coordinator.springLoadingSettled()
      #expect(!isExpanded("a"))
      #expect(host.expansion.isEmpty)
    }

    @Test func leavingTheOutlineClosesSpringLoadedElementsAndAllowsReentry() async {
      coordinator.springLoadingDelayOverride = .milliseconds(10)
      host.canDrag = { _ in true }
      update()
      let dragged = writer(for: "c") as? NSPasteboardItem
      await hover(onto: "a")
      await hover(onto: "a2")
      leaveOutline()
      #expect(!isExpanded("a"))
      #expect(!isExpanded("a2"))
      #expect(host.expansion.isEmpty)
      // The drag goes on: its elements are still known, and hovering opens folders again.
      #expect(dragged.map { coordinator.draggedIDs(in: [$0]) } == ["c"])
      await hover(onto: "a")
      #expect(isExpanded("a"))
    }

    @Test func leavingTheOutlineKeepsWhatTheHostExpanded() async {
      coordinator.springLoadingDelayOverride = .milliseconds(10)
      update()
      await hover(onto: "a")
      host.expansion.insert("a")
      leaveOutline()
      #expect(isExpanded("a"))
      #expect(host.expansion == ["a"])
    }

    @Test func keepsStateWhenDataChanges() {
      host.expansion = ["a"]
      host.single = "a1"
      update()

      host.roots.append(.leaf("d"))
      update()
      #expect(visibleIDs == ["a", "a1", "a2", "b", "c", "d"])
      #expect(outlineView.selectedRow == 1)
    }

    @Test func keepsAMovedGroupExpanded() {
      host.roots = [.group("a", [.group("f", [.leaf("f1")])]), .group("b", [.leaf("b1")])]
      host.expansion = ["a", "b", "f"]
      update()
      #expect(visibleIDs == ["a", "f", "f1", "b", "b1"])

      host.roots = [.group("a"), .group("b", [.leaf("b1"), .group("f", [.leaf("f1")])])]
      update()
      #expect(visibleIDs == ["a", "b", "b1", "f", "f1"])
    }

    @Test func updatesRowContentInPlace() throws {
      host.roots = [.leaf("x")]
      update()
      let before = try #require(item("x") as? NodeBox<String>)

      host.roots = [.leaf("x"), .leaf("y")]
      update()
      // The same item object is kept, so AppKit keeps its row state.
      #expect((item("x") as? NodeBox<String>) === before)
    }

    @Test(arguments: 0..<150)
    func matchesVisibleRowsAfterRandomEdits(seed: Int) {
      var random = SeededRandom(seed: UInt64(seed) &+ 7)
      host.roots = RandomTree.make(using: &random)
      let ids = RandomTree.allIDs(host.roots)
      host.expansion = Set(ids.filter { _ in random.next() % 2 == 0 })
      // Group rows make AppKit load rows while it starts an update; cover them as well.
      if seed % 2 == 0 {
        host.sectionTitle = { $0.children != nil ? $0.id : nil }
      }
      update()

      for _ in 0..<3 {
        host.roots = RandomTree.edit(host.roots, using: &random)
        update()
        let expected = OutlineTree(host.roots, children: \.children)
          .visibleRows(expanded: host.expansion).map(\.id)
        #expect(visibleIDs == expected, "seed \(seed)")
      }
    }

    @Test func keepsTheSelectionOfRemovedElementsInTheBinding() {
      host.single = "c"
      update()
      host.roots.removeLast()
      update()
      #expect(outlineView.selectedRowIndexes.isEmpty)
      #expect(host.single == "c")

      host.roots = sampleRoots
      update()
      #expect(outlineView.selectedRowIndexes == [2])
    }

    @Test func keepsRemovedElementsInAMultipleSelection() {
      host.multiple = ["a", "c"]
      update(multipleSelection: true)
      host.roots.removeLast()
      update(multipleSelection: true)
      #expect(outlineView.selectedRowIndexes == [0])
      #expect(host.multiple == ["a", "c"])
    }

    @Test func rejectsDropsOfElementsRemovedDuringTheDrag() {
      host.drop = acceptAll()
      update()
      #expect(coordinator.resolveDrop(of: ["c"], onto: item("b"), childIndex: -1) != nil)

      host.roots.removeLast()
      update()
      #expect(coordinator.resolveDrop(of: ["c"], onto: item("b"), childIndex: -1) == nil)
    }

    @Test func resolvesTheDropAgainstDataChangedDuringTheDrag() {
      var performed: OutlineDropProposal<String>?
      host.drop = acceptAll(recording: { proposal, _ in performed = proposal })
      update()
      // Roots a b c: moving c to the end needs no adjustment.
      #expect(
        coordinator.resolveDrop(of: ["c"], onto: nil, childIndex: 2)?.proposal
          .insertionIndexAfterRemoval == 2)

      // With a removed, c sits at index 1, before the insertion point.
      host.roots.removeFirst()
      update()
      #expect(coordinator.performDrop(of: ["c"], onto: nil, childIndex: 2))
      #expect(performed?.insertionIndexAfterRemoval == 1)
    }

    @Test func ignoresSpringLoadedElementsRemovedDuringTheDrag() async {
      coordinator.springLoadingDelayOverride = .milliseconds(10)
      host.drop = acceptAll()
      update()
      await hover(onto: "a")
      #expect(visibleIDs == ["a", "a1", "a2", "b", "c"])

      host.roots.removeFirst()
      update()
      coordinator.endSpringLoading()
      #expect(visibleIDs == ["b", "c"])
      #expect(host.expansion.isEmpty)
    }

    // MARK: Clicks

    @Test func clickingASelectableRowTakesFocusFromTheDetailAndEnablesKeyboardNavigation() throws {
      host.single = "b"
      var activated: Set<String> = []
      host.primaryAction = { activated = $0 }
      update()
      let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 640, height: 480), styleMask: [.titled],
        backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      defer { window.close() }
      let root = try #require(window.contentView)
      outlineView.frame = CGRect(x: 0, y: 0, width: 320, height: 480)
      root.addSubview(outlineView)
      let detailField = NSTextField(string: "Detail name")
      detailField.frame = CGRect(x: 330, y: 100, width: 260, height: 30)
      root.addSubview(detailField)
      #expect(window.makeFirstResponder(detailField))
      coordinator.handleClick(onRow: 1, at: nil)
      #expect(window.firstResponder === outlineView)
      let down = try #require(
        NSEvent.keyEvent(
          with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
          windowNumber: window.windowNumber, context: nil, characters: "\u{F701}",
          charactersIgnoringModifiers: "\u{F701}", isARepeat: false, keyCode: 125))
      window.firstResponder?.keyDown(with: down)
      #expect(host.single == "c")
      update()
      #expect(window.firstResponder === outlineView)
      let commandO = try #require(
        NSEvent.keyEvent(
          with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
          windowNumber: window.windowNumber, context: nil, characters: "o",
          charactersIgnoringModifiers: "o", isARepeat: false, keyCode: 31))
      #expect(window.performKeyEquivalent(with: commandO))
      #expect(activated == ["c"])
    }

    @Test func rowFocusChangesLeaveInlineEditorsAndUnrelatedDetailEditsAlone() throws {
      host.single = "c"
      host.canRename = { _ in true }
      host.renaming = "c"
      update()
      let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 640, height: 480), styleMask: [.titled],
        backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      defer { window.close() }
      let root = try #require(window.contentView)
      outlineView.frame = CGRect(x: 0, y: 0, width: 320, height: 480)
      root.addSubview(outlineView)
      let renameField = NSTextField(string: "Inline name")
      renameField.frame = CGRect(x: 40, y: 100, width: 260, height: 30)
      outlineView.addSubview(renameField)
      #expect(window.makeFirstResponder(renameField))
      let editor = window.firstResponder
      coordinator.handleClick(onRow: 2, at: nil)
      #expect(window.firstResponder === editor)
      update()
      #expect(window.firstResponder === editor)
      host.renaming = nil
      let detailField = NSTextField(string: "Detail name")
      detailField.frame = CGRect(x: 330, y: 100, width: 260, height: 30)
      root.addSubview(detailField)
      #expect(window.makeFirstResponder(detailField))
      let detailEditor = window.firstResponder
      host.single = "b"
      update()
      #expect(window.firstResponder === detailEditor)
      coordinator.handleClick(onRow: -1, at: nil)
      #expect(window.firstResponder === detailEditor)
    }

    @Test func clickingAnUnselectableContainerTogglesIt() {
      host.isSelectable = { $0.children == nil }
      update()
      coordinator.handleClick(onRow: 0, at: nil)
      #expect(host.expansion == ["a"])
      coordinator.handleClick(onRow: 0, at: nil)
      #expect(host.expansion.isEmpty)
    }

    @Test func clickingASectionHeaderLeavesTogglingToAppKit() async {
      host.sectionTitle = { $0.id == "a" ? "A" : nil }
      host.expansion = ["a"]
      host.primaryAction = { _ in }
      coordinator.doubleClickDelayOverride = .zero
      update()
      coordinator.handleClick(onRow: 0, at: nil)
      await coordinator.pendingToggleSettled()
      #expect(host.expansion == ["a"])
      #expect(outlineView.isItemExpanded(item("a")))
    }

    @Test func clickingASelectableRowOrNoRowDoesNotToggle() {
      host.isSelectable = { $0.id != "a" }
      update()
      coordinator.handleClick(onRow: 2, at: nil)  // c, selectable
      coordinator.handleClick(onRow: -1, at: nil)
      #expect(host.expansion.isEmpty)
    }

    @Test func clickingTheDisclosureTriangleIsLeftToAppKit() {
      host.isSelectable = { $0.children == nil }
      update()
      let triangle = outlineView.frameOfOutlineCell(atRow: 0)
      coordinator.handleClick(onRow: 0, at: CGPoint(x: triangle.midX, y: triangle.midY))
      #expect(host.expansion.isEmpty)
    }

    @Test func togglesAfterTheDoubleClickIntervalWithAPrimaryAction() async {
      host.isSelectable = { $0.children == nil }
      host.primaryAction = { _ in }
      update()
      coordinator.doubleClickDelayOverride = .milliseconds(10)
      coordinator.handleClick(onRow: 0, at: nil)
      #expect(host.expansion.isEmpty)
      await coordinator.pendingToggleSettled()
      #expect(host.expansion == ["a"])
    }

    @Test func doubleClickingRunsThePrimaryActionInsteadOfToggling() async {
      var activated: Set<String>?
      host.isSelectable = { $0.children == nil }
      host.primaryAction = { activated = $0 }
      update()
      coordinator.doubleClickDelayOverride = .seconds(10)
      coordinator.handleClick(onRow: 0, at: nil)
      coordinator.handleDoubleClick(onRow: 0)
      await coordinator.pendingToggleSettled()
      #expect(activated == ["a"])
      #expect(host.expansion.isEmpty)

      coordinator.handleDoubleClick(onRow: -1)
      #expect(activated == ["a"])
    }

    @Test func detachingCancelsAPendingToggle() async {
      host.isSelectable = { $0.children == nil }
      host.primaryAction = { _ in }
      update()
      coordinator.doubleClickDelayOverride = .milliseconds(10)
      coordinator.handleClick(onRow: 0, at: nil)
      coordinator.detach()
      await coordinator.deferredEffectsSettled()
      #expect(host.expansion.isEmpty)
    }

    @Test func forwardsClicksFromTheClickTarget() {
      let target = OutlineClickTarget()
      var clicks: [String] = []
      target.onClick = { clicks.append("click") }
      target.onDoubleClick = { clicks.append("double") }
      target.click(nil)
      target.doubleClick(nil)
      #expect(clicks == ["click", "double"])
    }

    // MARK: Dragging details

    @Test func forgetsTheDragTokensWhenTheDragEnds() throws {
      host.canDrag = { _ in true }
      update()
      let row = try #require(item("c"))
      let writer = try #require(
        coordinator.outlineView(outlineView, pasteboardWriterForItem: row) as? NSPasteboardItem)
      #expect(coordinator.draggedIDs(in: [writer]) == ["c"])
      coordinator.endDrag()
      #expect(coordinator.draggedIDs(in: [writer]).isEmpty)
    }

    // MARK: Drag session

    @Test func endsADragThatBeganOnceAsNotDropped() {
      update()
      coordinator.dragBegan(with: ["c"])
      #expect(coordinator.dragTracker.isActive)
      #expect(coordinator.endDrag() == OutlineDragEnd(ids: ["c"], outcome: .notDropped))
      #expect(coordinator.endDrag() == nil)
    }

    @Test func reportsNoSessionForADragThatNeverBegan() {
      update()
      coordinator.dragBegan(with: [])
      #expect(!coordinator.dragTracker.isActive)
      #expect(coordinator.endDrag() == nil)
    }

    @Test func reportsAPerformedDropWithItsOperation() {
      host.drop = acceptAll()
      update()
      coordinator.dragBegan(with: ["a"])
      #expect(coordinator.performDrop(of: ["a"], onto: nil, childIndex: 3))
      #expect(coordinator.endDrag()?.outcome == .performed(.move))
    }

    @Test func reportsADropTheHostDeclinedToPerformAsRejected() {
      host.drop = OutlineDropHandler(validate: { _ in .accept(.copy) }, perform: { _, _ in false })
      update()
      coordinator.dragBegan(with: ["a"])
      #expect(!coordinator.performDrop(of: ["a"], onto: nil, childIndex: 3, copying: true))
      #expect(coordinator.endDrag()?.outcome == .rejected)
    }

    @Test func reportsAReleaseWhereTheOutlineForbidsTheDropAsRejected() {
      host.drop = acceptAll()
      update()
      coordinator.dragBegan(with: ["a"])
      #expect(coordinator.validateDrop(of: ["a"], onto: item("a"), childIndex: 0) == [])
      #expect(coordinator.endDrag()?.outcome == .rejected)
    }

    @Test func forgetsAForbiddenPlaceWhenTheDragMovesOn() {
      host.drop = acceptAll()
      update()
      coordinator.dragBegan(with: ["a"])
      #expect(coordinator.validateDrop(of: ["a"], onto: item("a"), childIndex: 0) == [])
      #expect(coordinator.validateDrop(of: ["a"], onto: nil, childIndex: 3) == .move)
      #expect(coordinator.endDrag()?.outcome == .notDropped)
    }

    @Test func forgetsAForbiddenPlaceWhenTheDragLeavesTheOutline() {
      host.drop = acceptAll()
      update()
      coordinator.dragBegan(with: ["a"])
      #expect(coordinator.validateDrop(of: ["a"], onto: item("a"), childIndex: 0) == [])
      leaveOutline()
      #expect(coordinator.endDrag()?.outcome == .notDropped)
    }

    @Test func detachingEndsTheSession() async {
      update()
      coordinator.dragBegan(with: ["c"])
      coordinator.detach()
      #expect(!coordinator.dragTracker.isActive)
      #expect(coordinator.endDrag() == nil)
      // The host hears of the end after the update that detached the outline.
      #expect(host.dragEvents == [.began(ids: ["c"])])
      await coordinator.dragTracker.reportsSettled()
      #expect(host.dragEvents == [.began(ids: ["c"]), .ended(ids: ["c"], outcome: .notDropped)])
    }

    @Test func reportsTheStartAndTheEndOfADragToTheHost() {
      host.drop = acceptAll()
      update()
      coordinator.dragBegan(with: ["a"])
      #expect(coordinator.validateDrop(of: ["a"], onto: item("a"), childIndex: 0) == [])
      #expect(coordinator.performDrop(of: ["a"], onto: nil, childIndex: 3))
      coordinator.endDrag()
      coordinator.endDrag()
      #expect(
        host.dragEvents == [.began(ids: ["a"]), .ended(ids: ["a"], outcome: .performed(.move))])
    }

    @Test func drawsTheHostsSummaryOfADrag() throws {
      var asked: [[String]] = []
      host.dragPreview = { ids in
        asked.append(ids)
        return AnyView(Text("\(ids.count) Items").frame(width: 120, height: 30))
      }
      update()
      let image = try #require(coordinator.dragSummaryImage(for: ["a", "c"]))
      #expect(image.size == NSSize(width: 120, height: 30))
      #expect(asked == [["a", "c"]])
    }

    @Test func keepsTheRowImagesWithoutASummary() {
      update()
      #expect(coordinator.dragSummaryImage(for: ["a"]) == nil)
      host.dragPreview = { _ in nil }
      update()
      #expect(coordinator.dragSummaryImage(for: ["a"]) == nil)
    }

    @Test func reportsNothingWithoutADragThatBegan() {
      host.canDrag = { _ in true }
      update()
      _ = writer(for: "c")
      coordinator.endDrag()
      #expect(host.dragEvents.isEmpty)
    }

    @Test func treatsAnOptionLimitedMaskAsACopyRequest() {
      typealias Coordinator = OutlineCoordinator<TestItem, Text>
      #expect(Coordinator.isCopyRequested(mask: [.copy]))
      #expect(!Coordinator.isCopyRequested(mask: [.copy, .move]))
      #expect(!Coordinator.isCopyRequested(mask: [.move]))
      #expect(OutlineDropOperation.move.dragOperation == .move)
      #expect(OutlineDropOperation.copy.dragOperation == .copy)
    }

    @Test func followsTheSystemsSpringLoadingPreferences() throws {
      let defaults = try #require(UserDefaults(suiteName: "GMSnagNavTests.\(UUID())"))
      coordinator.systemDefaults = defaults
      update()
      #expect(coordinator.springLoadingDelay == .seconds(0.5))

      defaults.set(0.8, forKey: "com.apple.springing.delay")
      #expect(coordinator.springLoadingDelay == .seconds(0.8))

      defaults.set(false, forKey: "com.apple.springing.enabled")
      #expect(coordinator.springLoadingDelay == nil)

      host.springLoading = .enabled
      update()
      #expect(coordinator.springLoadingDelay == .seconds(0.8))

      host.springLoading = .disabled
      update()
      #expect(coordinator.springLoadingDelay == nil)
    }

    // MARK: Updates

    @Test func acceptsUpdatesBeforeItIsAttached() {
      let detached = OutlineCoordinator<TestItem, Text>()
      detached.update(
        with: AppKitOutlineRenderer(
          tree: OutlineTree(sampleRoots, children: \.children), selection: .none,
          expansion: .constant([]), behavior: OutlineBehavior(), appearance: OutlineAppearance(),
          rowContent: { Text($0.id) }))
      #expect(detached.outlineView == nil)
    }

    @Test func reloadsInsteadOfAnimatingVeryLargeChanges() {
      host.roots = (0..<300).map { .leaf("old\($0)") }
      update()
      host.roots = (0..<300).map { .leaf("new\($0)") }
      update()
      #expect(visibleIDs == host.roots.map(\.id))
    }

    @Test func usesANativeMenuOnlyForMenuItems() {
      update()
      #expect(outlineView.menu == nil)
      #expect(!outlineView.rowsShowHostedMenus)

      host.contextMenu = { _ in AnyView(Button("Delete") {}) }
      update()
      #expect(outlineView.menu == nil)
      #expect(outlineView.rowsShowHostedMenus)

      host.contextMenuItems = { _ in [.action("Delete") {}] }
      update()
      #expect(outlineView.menu != nil)
      #expect(!outlineView.rowsShowHostedMenus)
    }

    @Test func fillsTheNativeMenuForTheClickedRowOrEmptySpace() throws {
      var requested: [Set<String>] = []
      host.single = "c"
      host.contextMenuItems = { ids in
        requested.append(ids)
        return [
          .action("Open") {},
          .divider,
          .menu("Move to", children: [.action("Top Level", isDisabled: true) {}]),
        ]
      }
      update()
      let menu = try #require(outlineView.menu)
      // No row was clicked: empty space.
      coordinator.menuNeedsUpdate(menu)
      #expect(requested == [[]])
      #expect(menu.items.map(\.title) == ["Open", "", "Move to"])
      #expect(menu.items[1].isSeparatorItem)
      #expect(menu.items[2].submenu?.items.first?.isEnabled == false)

      // Rows: a, b, c. The selected row applies to the selection, others to themselves.
      #expect(coordinator.contextMenuIDs(forRow: 2) == ["c"])
      #expect(coordinator.contextMenuIDs(forRow: 0) == ["a"])
    }

    @Test func nativeMenuItemsRunTheirActions() throws {
      var performed = false
      let items = OutlineMenuItem.nativeItems(for: [
        .action("Delete", systemImage: "trash") { performed = true }
      ])
      let item = try #require(items.first)
      #expect(item.image != nil)
      let target = try #require(item.target as? OutlineMenuActionTarget)
      target.performAction(item)
      #expect(performed)
    }

    @Test func attachesTheContextMenuToRows() {
      host.contextMenu = { _ in AnyView(Button("Delete") {}) }
      update()
      let cell = coordinator.outlineView(outlineView, viewFor: nil, item: item("c")!)
      #expect(cell is HostingCellView)
    }
  }

#endif
