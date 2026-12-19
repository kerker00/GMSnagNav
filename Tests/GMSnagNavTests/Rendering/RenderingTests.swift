#if os(macOS)
  import AppKit
  import Observation
  import SwiftUI
  import Testing

  @testable import GMSnagNav

  /// Renders the package's SwiftUI views in an offscreen window, so their bodies run as in an
  /// app: the outline with every modifier, its empty content, renaming, menus and navigation.
  @MainActor
  @Suite struct RenderingTests {
    @Observable final class Host {
      var badgeText = "New"
      var pinsRows = false
      var movesAllowed = true
      var locale = Locale(identifier: "en_US")
      @ObservationIgnored var hostedLocales: Set<String> = []
      var selection: String?
      var expansion: Set<String> = ["a"]
      var renaming: String?
      var renamed: [String] = []
    }

    let host = Host()

    private var selection: Binding<String?> {
      Binding(get: { [host] in host.selection }, set: { [host] in host.selection = $0 })
    }

    private var expansion: Binding<Set<String>> {
      Binding(get: { [host] in host.expansion }, set: { [host] in host.expansion = $0 })
    }

    private var renaming: Binding<String?> {
      Binding(get: { [host] in host.renaming }, set: { [host] in host.renaming = $0 })
    }

    /// Lays out `view` in an offscreen window and lets SwiftUI run its updates.
    @discardableResult
    private func render<Content: View>(_ view: Content) -> NSWindow {
      let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 320, height: 480), styleMask: [.titled],
        backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.contentView = NSHostingView(rootView: view)
      window.contentView?.layoutSubtreeIfNeeded()
      RunLoop.main.run(until: Date().addingTimeInterval(0.05))
      window.contentView?.layoutSubtreeIfNeeded()
      return window
    }

    private func outline(_ roots: [TestItem]) -> SnagOutline<[TestItem], OutlineLabel> {
      SnagOutline(roots, children: \.children, selection: selection, expansion: expansion) {
        OutlineLabel($0.id, systemImage: "folder")
      }
    }

    @Test(arguments: [false, true])
    func hierarchyEligibilityDoesNotRebuildLiveTreesPerVisibleRow(enabled: Bool) {
      var reads = 0
      let actions = OutlineActions(
        data: {
          reads += 1
          return sampleRoots
        }, children: \.children, perform: { _, _ in true })
      var content = outline(sampleRoots).onOutlineDrop(actions)
      if enabled { content = content.outlineHierarchyMovable() }
      let window = render(content)
      defer { window.close() }
      #expect(reads == 0)
    }

    @Test func rendersAnOutlineWithEveryModifier() {
      host.renaming = "a1"
      let window = render(
        SnagOutline(sampleRoots, children: \.children, selection: selection, expansion: expansion) {
          OutlineLabel($0.id, systemImage: "folder")
        }
        .outlineSelectable { _ in true }
        .outlinePrimaryAction { _ in }
        .outlineContextMenuItems { _ in
          [.action("Delete", systemImage: "trash", role: .destructive) {}, .divider]
        }
        .outlineSwipeActions { _ in [] }
        .outlineDraggable()
        .onOutlineDrop { _, _ in true }
        .outlineSections { $0.id == "b" ? "B" : nil }
        .outlineTypeSelect { $0.id }
        .outlineRenaming(renaming) { [host] _, name in host.renamed.append(name) }
        .outlineRevealsSelection(false)
        .outlineEmptyContent { Text("Nothing") }
        .outlineStyle(.sidebar)
        .outlineIndentation(16)
        .outlineAppKitConfiguration { $0.rowSizeStyle = .large }
        .onOutlineDuplicateIDs { _ in })
      let outlineView = window.contentView?.firstDescendant(of: NSOutlineView.self)
      #expect(outlineView?.numberOfRows == 5)
      #expect(outlineView?.rowSizeStyle == .large)
      window.close()
    }

    @Test func rendersTheEmptyContentForAnEmptyOutline() {
      let window = render(
        outline([]).outlineEmptyContent { Text("Nothing here") }
          .outlineContextMenu { _ in Button("New Folder") {} })
      #expect(window.contentView?.firstDescendant(of: NSOutlineView.self)?.numberOfRows == 0)
      window.close()
    }

    @Test func rendersAnOutlineWithoutSelectionOrExpansionBinding() {
      let window = render(
        SnagOutline(sampleRoots, children: { $0.children }) { Text($0.id) }
          .outlineContextMenu { _ in Button("Info") {} })
      #expect(window.contentView?.firstDescendant(of: NSOutlineView.self)?.numberOfRows == 3)
      window.close()
    }

    @Test func rendersRenamableTextInAndOutsideARenamingRow() {
      var ended: [String?] = []
      let session = OutlineRenameSession { _, name, _ in ended.append(name) }
      render(
        VStack {
          OutlineRenamableText("Plain")
          OutlineRenamableText("Edited").environment(\.outlineRenameSession, session)
          OutlineLabel("Label", systemImage: "folder")
            .environment(\.outlineRenameSession, session)
        }
      ).close()
      #expect(ended.allSatisfy { $0 == nil || $0 == "Edited" || $0 == "Label" })
    }

    @Test func rendersMenuItemsAsSwiftUIContent() {
      // Inline rather than inside a closed menu, whose content SwiftUI builds only when it opens.
      render(
        VStack {
          OutlineMenuItemsView(items: [
            .action("New", systemImage: "plus") {},
            .action("Delete", role: .destructive) {},
            .action("Disabled", isDisabled: true) {},
            .divider,
            .menu("Move to", systemImage: "folder", children: [.action("Top Level") {}]),
            .menu("More", children: []),
          ])
        }
      ).close()
    }

    private struct ObservableDestinationContent: View {
      let host: Host
      let evaluated: (String) -> Void

      var body: some View {
        let actions = OutlineActions(
          data: { sampleRoots }, children: \.children, perform: { _, _ in true })
        let items = actions.destinationItems(for: ["c"], operation: .move) { element in
          evaluated(host.badgeText)
          return host.badgeText + element.id
        }
        OutlineMenuItems(items)
      }
    }

    @Test func destinationContentTracksHostTitleChangesWithoutAnOutline() {
      var evaluated: [String] = []
      let window = render(ObservableDestinationContent(host: host) { evaluated.append($0) })
      defer { window.close() }
      #expect(evaluated.contains("New"))
      host.badgeText = "Renamed"
      RunLoop.main.run(until: Date().addingTimeInterval(0.1))
      window.contentView?.layoutSubtreeIfNeeded()
      #expect(evaluated.contains("Renamed"))
    }

    @Test func hierarchyAccessibilityObservesLiveEligibilityAndProtectsStaleActions() throws {
      var performed = false
      let window = render(
        outline(sampleRoots)
          .outlineHierarchyMovable { [host] _ in host.movesAllowed }
          .onOutlineDrop { _, _ in
            performed = true
            return true
          })
      defer { window.close() }
      let view = try #require(window.contentView?.firstDescendant(of: NSOutlineView.self))
      let cell = try #require(view.view(atColumn: 0, row: 4, makeIfNecessary: true))
      let action = try #require(cell.accessibilityCustomActions()?.first)
      host.movesAllowed = false
      #expect(action.handler?() == false)
      #expect(!performed)
      RunLoop.main.run(until: Date().addingTimeInterval(0.1))
      window.contentView?.layoutSubtreeIfNeeded()
      #expect(cell.accessibilityCustomActions()?.isEmpty != false)
      host.movesAllowed = true
      RunLoop.main.run(until: Date().addingTimeInterval(0.1))
      window.contentView?.layoutSubtreeIfNeeded()
      #expect(cell.accessibilityCustomActions()?.first?.handler?() == true)
      #expect(performed)
      #expect(host.selection == nil)
    }

    @Test func generatedDestinationItemsExecuteThroughNativeMenusWithoutAnOutline() throws {
      var roots = sampleRoots
      var calls = 0
      let actions = OutlineActions(
        data: { roots }, children: \.children,
        perform: { _, _ in
          calls += 1
          return true
        })
      let items = actions.destinationItems(for: ["c"], operation: .move) { $0.id }
      let native = OutlineMenuItem.nativeItems(for: items)
      let target = try #require(native[0].target as? OutlineMenuActionTarget)
      target.performAction(native[0])
      #expect(calls == 1)
      roots.removeLast()
      target.performAction(native[0])
      #expect(calls == 1)
      // The normal SwiftUI output uses those same menu descriptors, with no native coordinator.
      render(OutlineMenuItems(items)).close()
    }

    @Test func observesPinChangesWithoutReplacingTheHostsTree() throws {
      let window = render(
        outline(sampleRoots).outlineDraggable().outlineReorderable()
          .outlinePinned { [host] in host.pinsRows && $0.id == "a" }
          .onOutlineDrop { _, _ in true })
      defer { window.close() }
      let view = try #require(window.contentView?.firstDescendant(of: NSOutlineView.self))
      let coordinator = try #require(view.dataSource as? OutlineCoordinator<TestItem, OutlineLabel>)
      let item = try #require(view.item(atRow: 0))
      let cell = try #require(view.view(atColumn: 0, row: 0, makeIfNecessary: true))
      #expect(coordinator.outlineView(view, pasteboardWriterForItem: item) != nil)
      #expect(cell.accessibilityCustomActions()?.count == 1)
      #expect(
        coordinator.resolveDrop(of: ["c"], onto: nil, childIndex: 0)?.proposal.target
          == .insert(into: nil, at: 0))
      host.pinsRows = true
      RunLoop.main.run(until: Date().addingTimeInterval(0.1))
      window.contentView?.layoutSubtreeIfNeeded()
      #expect(coordinator.outlineView(view, pasteboardWriterForItem: item) == nil)
      #expect(cell.accessibilityCustomActions()?.isEmpty != false)
      #expect(
        coordinator.resolveDrop(of: ["c"], onto: nil, childIndex: 0)?.proposal.target
          == .insert(into: nil, at: 1))
      host.pinsRows = false
      RunLoop.main.run(until: Date().addingTimeInterval(0.1))
      window.contentView?.layoutSubtreeIfNeeded()
      #expect(coordinator.outlineView(view, pasteboardWriterForItem: item) != nil)
      #expect(cell.accessibilityCustomActions()?.count == 1)
      #expect(
        coordinator.resolveDrop(of: ["c"], onto: nil, childIndex: 0)?.proposal.target
          == .insert(into: nil, at: 0))
    }

    @Test func asksForTheBadgesOfShownRowsOnly() {
      var asked: Set<String> = []
      let roots = (0..<500).map { TestItem.leaf("row \($0)") }
      let window = render(
        outline(roots).outlineBadge { item in
          asked.insert(item.id)
          return .count(1)
        })
      defer { window.close() }
      #expect(!asked.isEmpty)
      #expect(asked.count < 250)
    }

    @Test func observesStatusChangesWithoutReplacingTheHostsTree() {
      var evaluated: [String] = []
      let window = render(
        outline(sampleRoots).outlineBadge { [host] _ in
          evaluated.append(host.badgeText)
          return .text(host.badgeText)
        })
      defer { window.close() }
      #expect(evaluated.contains("New"))
      host.badgeText = "Synced"
      RunLoop.main.run(until: Date().addingTimeInterval(0.1))
      window.contentView?.layoutSubtreeIfNeeded()
      #expect(evaluated.contains("Synced"))
      let native = window.contentView?.firstDescendant(of: NSOutlineView.self)
      #expect(native?.numberOfRows == 5)
    }

    @Test func exposesNativeReorderingActionsAndRevalidatesBeforePerforming() throws {
      var allowed = true
      var performed = false
      let window = render(
        outline(sampleRoots).outlineBadge { _ in .count(3) }
          .outlineReorderable().onOutlineDrop(
            validate: { _ in allowed ? .accept(.move) : .reject },
            perform: { _, _ in
              performed = true
              return true
            }))
      defer { window.close() }
      let native = try #require(window.contentView?.firstDescendant(of: NSOutlineView.self))
      let first = try #require(native.view(atColumn: 0, row: 0, makeIfNecessary: true))
      #expect(first.accessibilityCustomActions()?.count == 1)
      let middle = try #require(native.view(atColumn: 0, row: 3, makeIfNecessary: true))
      let actions = try #require(middle.accessibilityCustomActions())
      #expect(actions.count == 2)
      #expect(actions.contains { $0.name == String(localized: "Move Up", bundle: .module) })
      #expect(actions.contains { $0.name == String(localized: "Move Down", bundle: .module) })
      allowed = false
      #expect(actions.first?.handler?() == false)
      #expect(!performed)
      allowed = true
      #expect(actions.first?.handler?() == true)
      #expect(performed)
      #expect(host.selection == nil)
    }

    @Test func showingAndHidingABadgePreservesTheRenameDraftAndFocus() throws {
      host.renaming = "a1"
      host.badgeText = ""
      let window = render(
        outline(sampleRoots)
          .outlineRenaming(renaming) { [host] _, name in host.renamed.append(name) }
          .outlineBadge { [host] item in item.id == "a1" ? .text(host.badgeText) : nil })
      defer { window.close() }
      let field = try #require(window.contentView?.firstDescendant(of: NSTextField.self))
      #expect(window.makeFirstResponder(field))
      let editor = try #require(field.currentEditor() as? NSTextView)
      editor.insertText("Uncommitted draft", replacementRange: NSRange(location: 0, length: 2))
      let selection = NSRange(location: 3, length: 4)
      editor.setSelectedRange(selection)
      #expect(host.renaming == "a1")
      host.badgeText = "New"
      RunLoop.main.run(until: Date().addingTimeInterval(0.1))
      window.contentView?.layoutSubtreeIfNeeded()
      #expect(host.renaming == "a1")
      #expect(window.firstResponder === editor)
      #expect(editor.string == "Uncommitted draft")
      #expect(editor.selectedRange() == selection)
      host.badgeText = ""
      RunLoop.main.run(until: Date().addingTimeInterval(0.1))
      window.contentView?.layoutSubtreeIfNeeded()
      #expect(host.renaming == "a1")
      #expect(window.firstResponder === editor)
      #expect(editor.string == "Uncommitted draft")
      #expect(editor.selectedRange() == selection)
      #expect(host.renamed.isEmpty)
    }

    private struct LocalizedOutline: View {
      let host: Host

      var body: some View {
        SnagOutline(sampleRoots, children: \.children) { _ in LocalizedRow(host: host) }
          .outlineBadge { _ in .count(1234) }
          .environment(\.locale, host.locale)
      }
    }

    private struct LocalizedRow: View {
      let host: Host
      @Environment(\.locale) private var locale

      var body: some View {
        Text("Row")
          .onChange(of: locale, initial: true) { host.hostedLocales.insert(locale.identifier) }
      }
    }

    @Test func forwardsLocaleChangesToHostedRows() {
      let window = render(LocalizedOutline(host: host))
      defer { window.close() }
      #expect(host.hostedLocales == ["en_US"])
      host.hostedLocales.removeAll()
      host.locale = Locale(identifier: "de_DE")
      RunLoop.main.run(until: Date().addingTimeInterval(0.1))
      window.contentView?.layoutSubtreeIfNeeded()
      #expect(host.hostedLocales == ["de_DE"])
    }

    @Test func accessibilityNamesFollowTheHostLocaleOverride() throws {
      let window = render(
        outline(sampleRoots).outlineReorderable()
          .onOutlineDrop { _, _ in true }
          .environment(\.locale, Locale(identifier: "de_DE")))
      defer { window.close() }
      let view = try #require(window.contentView?.firstDescendant(of: NSOutlineView.self))
      #expect(view.accessibilityLabel() == "Seitenleiste")
      let cell = try #require(view.view(atColumn: 0, row: 4, makeIfNecessary: true))
      #expect(cell.accessibilityCustomActions()?.map(\.name) == ["Nach oben verschieben"])
    }

    @Test(arguments: [
      OutlineBadge.count(4), .text("New"),
      .symbol(systemImage: "checkmark.circle", accessibilityLabel: "Synced"),
      .dot(accessibilityLabel: "Unread"),
      .progress(nil, accessibilityLabel: "Syncing"),
      .progress(0.4, accessibilityLabel: "Uploading"),
    ])
    func rendersBadgesAtAccessibilitySizesInRTL(badge: OutlineBadge) {
      let window = render(
        OutlineBadgedContent(badge: badge) { Text("A long outline title") }
          .environment(\.layoutDirection, .rightToLeft)
          .environment(\.dynamicTypeSize, .accessibility5))
      defer { window.close() }
      #expect(window.contentView?.fittingSize.height ?? 0 > 0)
    }

    @Test(arguments: [
      OutlineBadge.symbol(systemImage: "checkmark.circle", accessibilityLabel: "Synced"),
      .dot(accessibilityLabel: "Unread"),
      .progress(0.4, accessibilityLabel: "Uploading"),
    ])
    func rendersTintedBadgesOnSelectedRowsAndInLargeRows(badge: OutlineBadge) {
      for prominence in [BackgroundProminence.standard, .increased] {
        let window = render(
          OutlineBadgedContent(badge: badge) { Text("Title") }
            .environment(\.backgroundProminence, prominence)
            .environment(\.outlineRowTextSize, 15))
        defer { window.close() }
        #expect(window.contentView?.fittingSize.height ?? 0 > 0)
      }
    }

    @Test func rendersCompactNavigation() {
      var column = NavigationSplitViewColumn.sidebar
      render(
        NavigationSplitView {
          outline(sampleRoots)
        } detail: {
          Text("Detail")
        }
        .outlineCompactNavigation(
          selection: selection, column: Binding(get: { column }, set: { column = $0 }))
      ).close()
      #expect(column == .sidebar)
    }
  }

  extension NSView {
    /// The first view of the given type in this view's subtree, depth first.
    fileprivate func firstDescendant<View: NSView>(of type: View.Type) -> View? {
      for subview in subviews {
        if let match = subview as? View ?? subview.firstDescendant(of: type) { return match }
      }
      return nil
    }
  }

#endif
