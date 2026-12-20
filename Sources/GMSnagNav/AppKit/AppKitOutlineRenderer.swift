#if os(macOS)
  import AppKit
  import SwiftUI

  /// Renders an outline with a native `NSOutlineView` in source-list style.
  ///
  /// The host's bindings stay the source of truth. Every update applies the latest snapshot,
  /// expansion and selection to the outline; user interaction writes back into the bindings.
  struct AppKitOutlineRenderer<Element: Identifiable, RowContent: View>: NSViewRepresentable
  where Element.ID: Sendable {
    typealias ID = Element.ID

    let tree: OutlineTree<Element>
    let selection: OutlineSelection<ID>
    @Binding var expansion: Set<ID>
    var behavior: OutlineBehavior<Element>
    let appearance: OutlineAppearance
    var springLoading = SpringLoadingBehavior.automatic
    let rowContent: (Element) -> RowContent

    func makeCoordinator() -> OutlineCoordinator<Element, RowContent> {
      OutlineCoordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
      let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("GMSnagNav.Column"))
      column.resizingMask = .autoresizingMask

      let outlineView = SnagOutlineView()
      outlineView.addTableColumn(column)
      outlineView.outlineTableColumn = column
      outlineView.headerView = nil
      outlineView.rowSizeStyle = .default
      outlineView.floatsGroupRows = false
      outlineView.autosaveExpandedItems = false
      outlineView.allowsEmptySelection = true
      outlineView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle

      let scrollView = NSScrollView()
      scrollView.documentView = outlineView
      scrollView.hasVerticalScroller = true
      scrollView.autohidesScrollers = true
      scrollView.drawsBackground = false
      scrollView.borderType = .noBorder

      context.coordinator.attach(to: outlineView)
      context.coordinator.update(
        with: self, locale: context.environment.locale,
        layoutDirection: context.environment.layoutDirection)
      return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
      context.coordinator.update(
        with: self, locale: context.environment.locale,
        layoutDirection: context.environment.layoutDirection)
    }

    static func dismantleNSView(
      _ view: NSScrollView, coordinator: OutlineCoordinator<Element, RowContent>
    ) {
      coordinator.detach()
    }
  }

  /// Data source and delegate of the outline; translates between AppKit and the host's bindings.
  @MainActor
  final class OutlineCoordinator<Element: Identifiable, RowContent: View>: NSObject,
    NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate
  where Element.ID: Sendable {
    typealias ID = Element.ID
    typealias Renderer = AppKitOutlineRenderer<Element, RowContent>

    private(set) weak var outlineView: NSOutlineView?
    private var renderer: Renderer?
    private let renameOwnership = OutlineRenameOwnership<ID>()
    private var tree = OutlineTree<Element>([], children: { _ in nil })
    private var boxes: [ID: NodeBox<ID>] = [:]
    /// The private pasteboard type of rows dragged within the outline.
    static var draggedRowType: NSPasteboard.PasteboardType {
      NSPasteboard.PasteboardType("io.github.kerker00.gmsnagnav.outline-row")
    }
    /// The elements of the current drag session, keyed by the token written to the pasteboard.
    ///
    /// Only tokens travel on the pasteboard, so identifiers need not be `Codable`, and drags from
    /// other outlines or apps — whose tokens are unknown here — are ignored.
    private var draggedIDsByToken: [String: ID] = [:]
    /// The host's answers for the current drag and snapshot.
    private var dropCache = DropResolutionCache<ID>()
    /// The drag from this outline: begun, then ended once with its outcome.
    let dragTracker = OutlineDragTracker<ID>()
    /// Opens collapsed elements the pointer rests on during a drag.
    private lazy var springLoader = OutlineSpringLoader<ID>(
      hooks: .init(
        toClose: { [unowned self] opened, parent in
          self.tree.springLoadedToClose(opened, targetParent: parent)
        },
        canOpen: { [unowned self] id in !self.tree.children(of: id).isEmpty },
        delay: { [unowned self] in self.springLoadingDelay },
        candidate: { [unowned self] target in self.springLoadCandidate(for: target) },
        show: { [unowned self] opened, closed in
          self.showSpringLoading(opened: opened, closed: closed)
        }
      ))
    /// Collapsed elements opened temporarily by hovering over them during the current drag.
    private var springLoaded: [ID] { springLoader.opened }
    /// Finishes once the pending spring-loading has opened its element or was cancelled, for tests.
    func springLoadingSettled() async {
      await springLoader.settled()
    }
    /// Where the system's spring-loading preferences are read from; replaced in tests.
    var systemDefaults = UserDefaults.standard

    /// Replaces the system's spring-loading delay, for tests.
    var springLoadingDelayOverride: Duration?
    /// Set while spring-loading opens or closes elements; such changes never reach the binding.
    private var isSpringLoading = false
    /// Whether the outline has loaded a snapshot; the first one is loaded without animation.
    private var hasLoaded = false
    private var locale = Locale.current
    /// Above this many steps, reloading everything is cheaper and calmer than animating them.
    static var maximumAnimatedChanges: Int { 250 }
    /// Set while the coordinator changes the outline itself, so AppKit's callbacks for those
    /// changes are not mistaken for user interaction and written back into the bindings.
    private var isApplyingUpdate = false
    /// Set while `batchingExpansion(in:_:)` changes the expansion of many items.
    private var isRestoringExpansion = false
    private let clickTarget = OutlineClickTarget()
    /// The delayed toggle of a clicked container and the focus return after renaming.
    private let deferred = OutlineDeferredEffects<OutlineDeferredEffect>()

    /// Replaces the system's double-click interval, for tests.
    var doubleClickDelayOverride: Duration?

    /// Finishes once a pending toggle has run or was cancelled, for tests.
    func pendingToggleSettled() async {
      await deferred.settled(.toggle)
    }

    /// Finishes once every pending deferred effect has run or was cancelled, for tests.
    func deferredEffectsSettled() async {
      await deferred.settled()
    }

    /// Connects the coordinator to an outline view as its data source, delegate and click target.
    func attach(to outlineView: NSOutlineView) {
      self.outlineView = outlineView
      outlineView.dataSource = self
      outlineView.delegate = self
      clickTarget.onClick = { [weak self] in self?.handleClick() }
      clickTarget.onDoubleClick = { [weak self] in self?.handleDoubleClick() }
      outlineView.target = clickTarget
      outlineView.action = #selector(OutlineClickTarget.click(_:))
      outlineView.doubleAction = #selector(OutlineClickTarget.doubleClick(_:))
      (outlineView as? SnagOutlineView)?.onReturn = { [weak self] in
        self?.handleReturn() ?? false
      }
      (outlineView as? SnagOutlineView)?.onPrimaryAction = { [weak self] in
        self?.handlePrimaryAction() ?? false
      }
      (outlineView as? SnagOutlineView)?.onReorder = { [weak self] direction in
        self?.handleReorderShortcut(direction) ?? false
      }
      (outlineView as? SnagOutlineView)?.onHierarchyMove = { [weak self] direction in
        self?.handleHierarchyShortcut(direction) ?? false
      }
      (outlineView as? SnagOutlineView)?.onHorizontalArrow = { [weak self] forward in
        self?.handleHorizontalArrow(forward: forward) ?? false
      }
      (outlineView as? SnagOutlineView)?.onDragExit = { [weak self] in self?.dragExited() }
      (outlineView as? SnagOutlineView)?.onDelete = { [weak self] in
        self?.handleDelete() ?? false
      }
      outlineView.registerForDraggedTypes([Self.draggedRowType])
      outlineView.setDraggingSourceOperationMask([.move, .copy], forLocal: true)
      outlineView.setDraggingSourceOperationMask([], forLocal: false)
    }

    // MARK: Updates

    /// Applies a new snapshot, expansion and selection to the outline.
    func update(
      with renderer: Renderer, locale: Locale = .current, layoutDirection: LayoutDirection? = nil
    ) {
      let interval = outlineSignposter.beginInterval(
        "Update", id: outlineSignposter.makeSignpostID(), "\(renderer.tree.count) elements")
      defer { outlineSignposter.endInterval("Update", interval) }
      var renderer = renderer
      renderer.behavior.renaming?.ownership = renameOwnership
      renameOwnership.update(renderer.behavior.renaming?.renaming.wrappedValue)
      self.renderer = renderer
      self.locale = locale
      self.layoutDirection = layoutDirection
      dragTracker.report = renderer.behavior.dragEvents
      let oldTree = tree
      renderer.behavior.reportDuplicateIDs(in: renderer.tree, previous: oldTree)
      tree = renderer.tree
      dropCache.removeAll()
      guard let outlineView else {
        boxes = boxes.filter { tree.contains($0.key) }
        return
      }
      (outlineView as? SnagOutlineView)?.outlineLayoutDirection = layoutDirection.map {
        $0 == .rightToLeft ? .rightToLeft : .leftToRight
      }

      let restoresKeyboardFocus = (outlineView as? SnagOutlineView)?.ownsKeyboardFocus == true

      isApplyingUpdate = true
      defer { isApplyingUpdate = false }

      switch renderer.selection {
      case .none, .single: outlineView.allowsMultipleSelection = false
      case .multiple: outlineView.allowsMultipleSelection = true
      }
      let reindented = applyAppearance(renderer.appearance, to: outlineView)
      applyContextMenu(to: outlineView)

      applyStructure(from: oldTree, to: outlineView, reloading: reindented)
      boxes = boxes.filter { tree.contains($0.key) }
      refreshVisibleRows()
      remeasureContentRows()
      restartPendingRename()
      applyExpansion(renderer.expansion)
      synchronizeSpringLoading()
      let selected = selectedIDs(in: renderer.selection)
      applySelection(selected)
      reveal.hostSelected(
        selected, in: tree, expansion: renderer.$expansion,
        reveals: renderer.behavior.revealsSelection
          && renderer.behavior.navigation?.request.wrappedValue == nil)
      scrollToRevealedElement()
      navigation.update(renderer.behavior.navigation) { [weak self] request in
        self?.navigate(request) ?? .outlineUnavailable
      }
      hierarchyReveal.update(
        tree: tree, previous: oldTree, selection: selected,
        navigationPending: renderer.behavior.navigation?.request.wrappedValue != nil
      ) { [weak self] request in self?.revealHierarchy(request) }
      // Replacing hosted rows can move AppKit's first responder to the surrounding SwiftUI
      // view. Keep keyboard navigation in the outline, except when starting inline renaming.
      if restoresKeyboardFocus, renderer.behavior.renaming?.renaming.wrappedValue == nil {
        outlineView.window?.makeFirstResponder(outlineView)
      }
    }

    /// A visible row read its values from the host. When they differ from the ones this update
    /// used — the host changed its state without a new SwiftUI update of the outline — the
    /// outline updates once more with values asked for again.
    private func rowValuesChanged(_ state: OutlineRowState, of id: ID) {
      guard let renderer, let element = tree.element(id),
        renderer.behavior.resolvedRowState(of: element) != state, !hostValuesUpdateIsScheduled
      else { return }
      hostValuesUpdateIsScheduled = true
      // On the next pass of the run loop, like SwiftUI's own updates, also while tracking a drag;
      // not during this one, which may be SwiftUI's update.
      RunLoop.main.perform(inModes: [.common]) { [weak self] in
        MainActor.assumeIsolated { self?.updateHostValues() }
      }
    }

    private var hostValuesUpdateIsScheduled = false
    /// The layout direction of the last update, for updates the outline starts itself.
    private var layoutDirection: LayoutDirection?

    private func updateHostValues() {
      hostValuesUpdateIsScheduled = false
      guard var renderer, outlineView != nil else { return }
      renderer.behavior = renderer.behavior.resolvingHostValues()
      update(with: renderer, locale: locale, layoutDirection: layoutDirection)
    }

    /// Reveals elements the host selects; see `outlineRevealsSelection(_:)`.
    private let reveal = OutlineSelectionReveal<ID>()
    private let navigation = OutlineNavigationDriver<ID>()
    private let hierarchyReveal = OutlineHierarchyReveal<ID>()

    func selectionRevealSettled() async { await reveal.settled() }
    func navigationSettled() async { await navigation.settled() }
    func hierarchySettled() async { await hierarchyReveal.settled() }

    func detach() {
      reveal.cancel()
      renameOwnership.invalidate()
      cancelRenameRestart()
      hierarchyReveal.cancel()
      navigation.cancel()
      // A drag that began here ends with the outline; AppKit's later end then changes nothing.
      // SwiftUI detaches during an update, so the host hears of the end just after it.
      draggedIDsByToken.removeAll()
      dropCache.removeAll()
      endSpringLoading()
      dragTracker.endOutsideUpdate()
      deferred.cancelAll()
      renderer = nil
      outlineView = nil
    }

    private func revealHierarchy(_ request: OutlineHierarchyReveal<ID>.Request) {
      guard let renderer, let outlineView,
        renderer.behavior.navigation?.request.wrappedValue == nil,
        renderer.behavior.renaming?.renaming.wrappedValue == nil,
        selectedIDs(in: renderer.selection) == request.selection,
        tree.contains(request.source), tree.parent(of: request.source) == request.parent
      else { return }
      let keepsFocus =
        request.preservesKeyboardFocus
        && (outlineView as? SnagOutlineView)?.ownsKeyboardFocus == true
      isApplyingUpdate = true
      defer { isApplyingUpdate = false }
      renderer.expansion.formUnion(tree.ancestors(of: request.source))
      applyExpansion(renderer.expansion)
      applySelection(request.selection)
      let row = outlineView.row(forItem: box(for: request.source))
      if row >= 0 { outlineView.scrollRowToVisible(row) }
      if keepsFocus { outlineView.window?.makeFirstResponder(outlineView) }
    }

    private func navigate(_ request: OutlineNavigationRequest<ID>) -> OutlineNavigationResult {
      guard let renderer, let outlineView else { return .outlineUnavailable }
      if let id = request.target, !tree.contains(id) { return .elementNotFound }
      guard outlineView.window != nil else { return .outlineUnavailable }
      isApplyingUpdate = true
      defer { isApplyingUpdate = false }
      if let id = request.target {
        let expanded = renderer.expansion.union(tree.ancestors(of: id))
        renderer.expansion = expanded
        applyExpansion(expanded)
        applySelection(selectedIDs(in: renderer.selection))
        let row = outlineView.row(forItem: box(for: id))
        guard row >= 0 else { return .outlineUnavailable }
        reveal.didReveal()
        outlineView.scrollRowToVisible(row)
      }
      if request.takesFocus {
        guard renderer.behavior.renaming?.renaming.wrappedValue == nil,
          outlineView.window?.makeFirstResponder(outlineView) == true
        else { return .focusUnavailable }
      }
      return .completed
    }

    /// Scrolls the element waiting to be revealed into view once its row exists.
    private func scrollToRevealedElement() {
      guard let outlineView, let id = reveal.pending else { return }
      let row = outlineView.row(forItem: box(for: id))
      guard row >= 0 else { return }
      reveal.didReveal()
      outlineView.scrollRowToVisible(row)
    }

    /// Brings the outline's rows from the old snapshot to the current one, animated when possible.
    ///
    /// - Parameter reloading: Reloads all rows instead, for changes that affect every row.
    private func applyStructure(
      from oldTree: OutlineTree<Element>, to outlineView: NSOutlineView, reloading: Bool = false
    ) {
      let interval = outlineSignposter.beginInterval(
        "Structure", id: outlineSignposter.makeSignpostID())
      defer { outlineSignposter.endInterval("Structure", interval) }
      guard hasLoaded, !reloading else {
        hasLoaded = true
        outlineView.reloadData()
        return
      }
      let loaded = Set(boxes.values.filter { outlineView.isItemExpanded($0) }.map(\.id))
      guard
        let changes = tree.changes(
          from: oldTree, loaded: loaded, limit: Self.maximumAnimatedChanges)
      else {
        outlineSignposter.emitEvent(
          "Reload all rows", "more than \(Self.maximumAnimatedChanges) changes")
        outlineView.reloadData()
        return
      }
      guard !changes.isEmpty else { return }

      // Starting the update can make AppKit load rows it has not cached yet — for example to ask
      // the delegate which rows are group rows — while its row counts still describe the old
      // snapshot. Let the data source answer with that snapshot until the update has begun.
      let newTree = tree
      tree = oldTree
      outlineView.beginUpdates()
      tree = newTree
      // From here on the data source answers with the new snapshot; every step keeps the outline
      // consistent with it for the rows it has touched so far.
      for change in Self.batched(changes) {
        switch change {
        case .remove(let parent, let indices):
          outlineView.removeItems(
            at: indices, inParent: parent.map(box(for:)), withAnimation: .effectFade)
        case .insert(let parent, let indices):
          outlineView.insertItems(
            at: indices, inParent: parent.map(box(for:)), withAnimation: .effectFade)
        case .move(_, let fromParent, let fromIndex, let toParent, let toIndex):
          outlineView.moveItem(
            at: fromIndex, inParent: fromParent.map(box(for:)),
            to: toIndex, inParent: toParent.map(box(for:)))
        case .reload(let id):
          outlineView.reloadItem(box(for: id), reloadChildren: false)
        }
      }
      outlineView.endUpdates()
    }

    /// A step for `NSOutlineView`: like ``OutlineChange``, with runs of removals or insertions
    /// in one parent combined.
    enum BatchedChange: Equatable {
      case remove(parent: ID?, indices: IndexSet)
      case insert(parent: ID?, indices: IndexSet)
      case move(id: ID, fromParent: ID?, fromIndex: Int, toParent: ID?, toIndex: Int)
      case reload(ID)
    }

    /// Combines consecutive removals, and consecutive insertions, in the same parent.
    ///
    /// The diff removes from the back of a level and inserts from the front, so each index of
    /// such a run is still valid when the whole run is applied at once. One call per run instead
    /// of one per row saves most of AppKit's bookkeeping for large changes.
    static func batched(_ changes: [OutlineChange<ID>]) -> [BatchedChange] {
      var result: [BatchedChange] = []
      for change in changes {
        switch (change, result.last) {
        case (.remove(let parent, let index), .remove(let runParent, var indices))
        where parent == runParent && indices.first.map({ index < $0 }) == true:
          indices.insert(index)
          result[result.count - 1] = .remove(parent: parent, indices: indices)
        case (.insert(_, let parent, let index), .insert(let runParent, var indices))
        where parent == runParent && indices.last.map({ index > $0 }) == true:
          indices.insert(index)
          result[result.count - 1] = .insert(parent: parent, indices: indices)
        case (.remove(let parent, let index), _):
          result.append(.remove(parent: parent, indices: [index]))
        case (.insert(_, let parent, let index), _):
          result.append(.insert(parent: parent, indices: [index]))
        case (.move(let id, let fromParent, let fromIndex, let toParent, let toIndex), _):
          result.append(
            .move(
              id: id, fromParent: fromParent, fromIndex: fromIndex, toParent: toParent,
              toIndex: toIndex))
        case (.reload(let id), _):
          result.append(.reload(id))
        }
      }
      return result
    }

    /// Shows the current content in the visible rows, whose elements may have changed in place.
    private func refreshVisibleRows() {
      guard let outlineView else { return }
      for row in loadedRows(of: outlineView) {
        guard
          let cell = outlineView.view(atColumn: 0, row: row, makeIfNecessary: false)
            as? HostingCellView,
          let id = id(of: outlineView.item(atRow: row)),
          let content = rowContent(for: id)
        else { continue }
        configure(cell, for: id, content: content)
      }
    }

    /// The rows AppKit has views for: the visible ones and those it prepared around them.
    private func loadedRows(of outlineView: NSOutlineView) -> IndexSet {
      var rows = IndexSet()
      outlineView.enumerateAvailableRowViews { _, row in rows.insert(row) }
      return rows
    }

    /// Shows an element's content in a cell, laid out for the outline's style.
    private func configure(_ cell: HostingCellView, for id: ID, content: AnyView) {
      cell.show(content, for: id)
      cell.resetContentWidth()
      if contentMinimumHeight(of: id) != nil {
        cell.onContentWidthChange = { [weak self] width in self?.contentWidthChanged(width, of: id)
        }
      }
      cell.customActions = { [weak self] in self?.reorderingActions(for: id) ?? [] }
      let isSourceList = outlineView?.style == .sourceList
      // Plain rows reach the edge of the outline; keep accessories off it.
      cell.trailingInset = isSourceList ? 0 : 8
      cell.reservesShowHideButton =
        isSourceList && renderer?.behavior.sectionTitle(of: id, in: tree) != nil
    }

    /// The host's row content for an element, with the context menu attached.
    private func rowContent(for id: ID) -> AnyView? {
      guard let renderer, let element = tree.element(id) else { return nil }
      let sectionTitle = renderer.behavior.sectionTitle(of: id, in: tree)
      let content =
        if let title = sectionTitle {
          AnyView(OutlineSectionHeader(title: title))
        } else {
          AnyView(renderer.rowContent(element))
        }
      let session = renderer.behavior.renameSession(for: id, in: tree) { [weak self] in
        self?.takeFocusBack()
      }
      let behavior = renderer.behavior
      // Remember the values the row is shown with, to compare the row's own reading against.
      _ = behavior.resolvedRowState(of: element)
      let readValues = { behavior.liveRowValues(of: element) }
      let valuesChanged: @MainActor (OutlineRowState) -> Void = { [weak self] state in
        self?.rowValuesChanged(state, of: id)
      }
      let badged = OutlineRowValuesReader(
        read: readValues, changed: valuesChanged
      ) { values in
        OutlineRowChrome(
          badge: values.state.badge, accessory: sectionTitle == nil ? values.accessory : nil
        ) { content }
      }
      let row = AnyView(
        badged.environment(\.outlineRenameSession, session).environment(\.locale, locale))
      // Menu items show in the outline's native menu instead; see `applyContextMenu(to:)`.
      guard renderer.behavior.contextMenuItems == nil, let menu = renderer.behavior.contextMenu
      else { return row }
      let ids = activatedIDs(for: id)
      // The whole row opens the menu, not only the shape of its content.
      return AnyView(
        row.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
          .contentShape(.rect)
          .contextMenu { menu(ids) })
    }

    // MARK: Context menu

    /// The outline's native context menu, filled with the host's items when it opens.
    private lazy var nativeContextMenu: NSMenu = {
      let menu = NSMenu()
      menu.autoenablesItems = false
      // Only the host's items; AppKit would otherwise append services after a separator.
      menu.allowsContextMenuPlugIns = false
      menu.delegate = self
      return menu
    }()

    /// Shows menu items in a native menu, which AppKit opens for the whole row and marks the
    /// clicked row for, like the Finder. SwiftUI menus live in the rows instead.
    private func applyContextMenu(to outlineView: NSOutlineView) {
      guard let behavior = renderer?.behavior else { return }
      let menu = behavior.contextMenuItems == nil ? nil : nativeContextMenu
      if outlineView.menu !== menu { outlineView.menu = menu }
      (outlineView as? SnagOutlineView)?.rowsShowHostedMenus =
        behavior.contextMenuItems == nil && behavior.contextMenu != nil
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
      menu.removeAllItems()
      guard let items = renderer?.behavior.contextMenuItems,
        let ids = contextMenuIDs(forRow: outlineView?.clickedRow ?? -1)
      else { return }
      menu.items = OutlineMenuItem.nativeItems(for: items(ids))
    }

    /// The identifiers a context menu on `row` applies to: the selection if the row is part of
    /// it, otherwise the row's element. Empty space applies to no element, and offers no menu in
    /// outlines without selection.
    func contextMenuIDs(forRow row: Int) -> Set<ID>? {
      guard let renderer, let outlineView else { return nil }
      if row >= 0, let id = id(of: outlineView.item(atRow: row)) { return activatedIDs(for: id) }
      if case .none = renderer.selection { return nil }
      return []
    }

    /// Applies the style, the host's configuration and the indentation.
    ///
    /// - Returns: Whether the indentation changed. AppKit indents only rows and disclosure
    ///   triangles it creates from then on, so the visible rows need to be reloaded.
    private func applyAppearance(
      _ appearance: OutlineAppearance, to outlineView: NSOutlineView
    ) -> Bool {
      let style: NSTableView.Style =
        switch appearance.style {
        case .automatic, .sidebar: .sourceList
        case .plain: .plain
        }
      if outlineView.style != style { outlineView.style = style }
      // VoiceOver names a sidebar like SwiftUI's sidebar lists, instead of only "outline". Set
      // before the host's configuration, which may name it differently.
      outlineView.setAccessibilityLabel(
        style == .sourceList ? outlineLocalized("Sidebar", locale: locale) : nil)
      appearance.appKitConfiguration?(outlineView)
      // After the host's configuration: AppKit resets the indentation when the row size changes.
      guard outlineView.indentationPerLevel != appearance.indentation else { return false }
      outlineView.indentationPerLevel = appearance.indentation
      return true
    }

    private func applyExpansion(_ desired: Set<ID>) {
      guard let outlineView else { return }
      let current = Set(
        boxes.values.filter { outlineView.isItemExpanded($0) }.map(\.id))
      let changes = tree.expansionChanges(from: current, to: desired)
      guard !changes.collapse.isEmpty || !changes.expand.isEmpty else { return }
      batchingExpansion(in: outlineView) {
        // Spring-loaded elements stay open until the drag ends, even though the binding lacks
        // them.
        for id in changes.collapse where !springLoaded.contains(id) {
          outlineView.collapseItem(box(for: id))
        }
        // Items below a collapsed parent are not loaded and ignore `expandItem`; they are
        // expanded with their parent, which comes first.
        for id in changes.expand {
          let item = box(for: id)
          guard !outlineView.isItemExpanded(item) else { continue }
          outlineView.expandItem(item)
          guard outlineView.isItemExpanded(item) else { continue }
          expandDescendants(of: id, in: desired, outlineView: outlineView)
        }
      }
    }

    private func applySelection(_ ids: Set<ID>) {
      guard let outlineView else { return }
      let rows = IndexSet(ids.map { outlineView.row(forItem: box(for: $0)) }.filter { $0 >= 0 })
      if rows != outlineView.selectedRowIndexes {
        outlineView.selectRowIndexes(rows, byExtendingSelection: false)
      }
    }

    private func selectedIDs(in selection: OutlineSelection<ID>) -> Set<ID> {
      switch selection {
      case .none: []
      case .single(let binding): binding.wrappedValue.map { [$0] } ?? []
      case .multiple(let binding): binding.wrappedValue
      }
    }

    // MARK: Items

    private func box(for id: ID) -> NodeBox<ID> {
      if let box = boxes[id] { return box }
      let box = NodeBox(id)
      boxes[id] = box
      return box
    }

    private func id(of item: Any?) -> ID? {
      (item as? NodeBox<ID>)?.id
    }

    // MARK: NSOutlineViewDataSource

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
      tree.children(of: id(of: item)).count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
      box(for: tree.children(of: id(of: item))[index])
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
      guard let id = id(of: item) else { return false }
      // Empty containers show no disclosure triangle, matching the UIKit renderer.
      return !tree.children(of: id).isEmpty
    }

    // MARK: Dragging

    func outlineView(
      _ outlineView: NSOutlineView, pasteboardWriterForItem item: Any
    ) -> NSPasteboardWriting? {
      guard let behavior = renderer?.behavior, let id = id(of: item),
        let element = tree.element(id), behavior.isDraggable(element)
      else { return nil }
      let token = UUID().uuidString
      draggedIDsByToken[token] = id
      let pasteboardItem = NSPasteboardItem()
      pasteboardItem.setString(token, forType: Self.draggedRowType)
      return pasteboardItem
    }

    func outlineView(
      _ outlineView: NSOutlineView, draggingSession session: NSDraggingSession,
      willBeginAt screenPoint: NSPoint, forItems draggedItems: [Any]
    ) {
      let ids = draggedItems.compactMap { id(of: $0) }
      dragBegan(with: ids)
      showDragSummary(for: ids, in: session, at: screenPoint)
    }

    /// Replaces the images of the dragged rows with the host's summary, shown at the pointer.
    private func showDragSummary(
      for ids: [ID], in session: NSDraggingSession, at screenPoint: NSPoint
    ) {
      guard let outlineView, let window = outlineView.window,
        let image = dragSummaryImage(for: ids)
      else { return }
      let pointer = outlineView.convert(window.convertPoint(fromScreen: screenPoint), from: nil)
      let frame = NSRect(
        x: pointer.x - 16, y: pointer.y - image.size.height / 2,
        width: image.size.width, height: image.size.height)
      session.draggingFormation = .none
      var isFirst = true
      session.enumerateDraggingItems(
        options: [], for: outlineView, classes: [NSPasteboardItem.self], searchOptions: [:]
      ) { item, _, _ in
        if isFirst {
          item.setDraggingFrame(frame, contents: image)
          isFirst = false
        } else {
          item.imageComponentsProvider = { [] }
        }
      }
    }

    /// The host's summary of a drag of `ids`, drawn for the outline's window; `nil` without one.
    func dragSummaryImage(for ids: [ID]) -> NSImage? {
      guard !ids.isEmpty, let outlineView, let preview = renderer?.behavior.dragPreview?(ids)
      else { return nil }
      let scale = outlineView.window?.backingScaleFactor ?? 2
      let isDark = outlineView.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
      let traits = OutlineDragPreviewImage.Traits(
        scale: scale, colorScheme: isDark ? .dark : .light, locale: locale,
        layoutDirection: outlineView.userInterfaceLayoutDirection == .rightToLeft
          ? .rightToLeft : .leftToRight)
      guard let image = OutlineDragPreviewImage.render(preview, traits: traits) else { return nil }
      return NSImage(
        cgImage: image,
        size: NSSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale))
    }

    func outlineView(
      _ outlineView: NSOutlineView, draggingSession session: NSDraggingSession,
      endedAt screenPoint: NSPoint, operation: NSDragOperation
    ) {
      endDrag()
    }

    /// Starts the session of a drag of `ids` from this outline.
    func dragBegan(with ids: [ID]) {
      dragTracker.prepare(ids)
      dragTracker.begin()
    }

    /// Ends the hover work when a drag leaves the outline: a pending open no longer fires,
    /// spring-loaded elements close, and the host's answers are asked again on return. The drag
    /// itself goes on and may come back.
    func dragExited() {
      dragTracker.recordExit(from: ObjectIdentifier(self))
      dropCache.removeAll()
      endSpringLoading()
    }

    /// Ends the drag: forgets its tokens and cached answers, closes spring-loaded elements, and
    /// ends the session.
    ///
    /// - Returns: The session's elements and outcome, once for a drag that began.
    @discardableResult func endDrag() -> OutlineDragEnd<ID>? {
      draggedIDsByToken.removeAll()
      dropCache.removeAll()
      endSpringLoading()
      return dragTracker.end()
    }

    // MARK: Spring-loading

    /// The delay before a hovered element opens, or `nil` if spring-loading is off.
    ///
    /// Follows the system's spring-loading preference unless the host set
    /// `springLoadingBehavior(_:)` explicitly.
    var springLoadingDelay: Duration? {
      guard let renderer, renderer.springLoading != .disabled else { return nil }
      if let springLoadingDelayOverride { return springLoadingDelayOverride }
      let defaults = systemDefaults
      if renderer.springLoading == .automatic,
        defaults.object(forKey: "com.apple.springing.enabled") as? Bool == false
      {
        return nil
      }
      let delay = defaults.double(forKey: "com.apple.springing.delay")
      return .seconds(delay > 0 ? delay : 0.5)
    }

    private func synchronizeSpringLoading() {
      springLoader.resync()
    }

    /// Opens collapsed elements the pointer rests on and closes the ones it has left.
    func updateSpringLoading(hovering item: Any?, childIndex: Int) {
      springLoader.hover(target(item: item, childIndex: childIndex))
    }

    /// Closes what spring-loading opened, unless the host expanded it in the meantime — for
    /// example to reveal the elements just dropped into it.
    func endSpringLoading() {
      springLoader.end()
    }

    /// The collapsed element that dropping onto `target` would open.
    private func springLoadCandidate(for target: OutlineDropTarget<ID>) -> ID? {
      guard target.childIndex == nil, let id = target.parent, !tree.children(of: id).isEmpty,
        outlineView?.isItemExpanded(box(for: id)) == false
      else { return nil }
      return id
    }

    private func showSpringLoading(opened: [ID], closed: [ID]) {
      let expansion = renderer?.expansion ?? []
      for id in closed where !expansion.contains(id) {
        setSpringLoaded(id, expanded: false)
      }
      for id in opened {
        setSpringLoaded(id, expanded: true)
      }
    }

    private func setSpringLoaded(_ id: ID, expanded: Bool) {
      // The host may have removed the element during the drag.
      guard let outlineView, tree.contains(id) else { return }
      dropCache.removeAll()
      isSpringLoading = true
      defer { isSpringLoading = false }
      // Not through the animator: the expansion notifications must arrive while
      // `isSpringLoading` is set, so the temporary change never reaches the binding.
      if expanded {
        outlineView.expandItem(box(for: id))
      } else {
        outlineView.collapseItem(box(for: id))
      }
    }

    func outlineView(
      _ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?,
      proposedChildIndex index: Int
    ) -> NSDragOperation {
      validateDrop(
        of: draggedIDs(on: info.draggingPasteboard), onto: item, childIndex: index,
        copying: Self.isCopyRequested(by: info))
    }

    /// Answers AppKit's proposed position for dragged elements of this outline: follows it with
    /// spring-loading, moves the drop to a target the host redirected to, and records for the
    /// session whether the drop is allowed here.
    func validateDrop(
      of ids: [ID], onto item: Any?, childIndex index: Int, copying: Bool = false
    ) -> NSDragOperation {
      let interval = outlineSignposter.beginInterval(
        "Drop hover", id: outlineSignposter.makeSignpostID())
      defer { outlineSignposter.endInterval("Drop hover", interval) }
      guard !ids.isEmpty, let outlineView else { return [] }
      updateSpringLoading(hovering: item, childIndex: index)
      let drop = resolveDrop(of: ids, onto: item, childIndex: index, copying: copying)
      dragTracker.recordProposal(allowed: drop != nil, at: ObjectIdentifier(self))
      guard let drop else { return [] }
      if drop.proposal.target != target(item: item, childIndex: index) {
        outlineView.setDropItem(
          drop.proposal.target.parent.map(box(for:)),
          dropChildIndex: drop.proposal.target.childIndex ?? NSOutlineViewDropOnItemIndex)
      }
      return drop.operation.dragOperation
    }

    func outlineView(
      _ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?,
      childIndex index: Int
    ) -> Bool {
      performDrop(
        of: draggedIDs(on: info.draggingPasteboard), onto: item, childIndex: index,
        copying: Self.isCopyRequested(by: info))
    }

    /// Whether the user holds the Option key, which limits the drag to copying.
    static func isCopyRequested(by info: NSDraggingInfo) -> Bool {
      isCopyRequested(mask: info.draggingSourceOperationMask)
    }

    /// Whether a drag's source operation mask is limited to copying, as while Option is held.
    static func isCopyRequested(mask: NSDragOperation) -> Bool {
      mask.contains(.copy) && !mask.contains(.move)
    }

    /// Asks the host where and how dragged elements may be dropped at AppKit's proposed position.
    ///
    /// - Returns: The proposal — with a redirected target if the host asked for one — and the
    ///   accepted operation, or `nil` if the drop is not allowed.
    func resolveDrop(
      of ids: [ID], onto item: Any?, childIndex: Int, copying: Bool = false
    ) -> (proposal: OutlineDropProposal<ID>, operation: OutlineDropOperation)? {
      guard let renderer, let drop = renderer.behavior.drop, !ids.isEmpty else { return nil }
      let target = target(item: item, childIndex: childIndex)
      // The host's current pins, read once per drag: rows out of view do not track theirs.
      let isPinned = renderer.behavior.liveIsPinned ?? renderer.behavior.isPinned
      let sources = dropCache.sources(for: ids) {
        drop.dragSources(ids, tree: tree, isPinned: isPinned)
      }
      let lastPinnedIndex = dropCache.pinnedSpans.lastPinnedIndex(in: tree, isPinned: isPinned)
      let expanded = renderer.expansion.union(springLoaded)
      let tree = tree
      // Plain values and no nested closures here: the Swift 6.2 compiler crashes in its
      // sendability analysis on the nested form.
      return dropCache.resolution(for: ids, target: target, isCopyRequested: copying) {
        let signpost = outlineSignposter.beginInterval(
          "Drop resolution", id: outlineSignposter.makeSignpostID(), "\(ids.count) dragged")
        defer { outlineSignposter.endInterval("Drop resolution", signpost) }
        return drop.resolve(
          sources: sources, target: target, tree: tree, expanded: expanded,
          isCopyRequested: copying, isPinned: isPinned, lastPinnedIndex: lastPinnedIndex)
      }
    }

    /// Validates the drop once more and lets the host perform it.
    func performDrop(
      of ids: [ID], onto item: Any?, childIndex: Int, copying: Bool = false
    ) -> Bool {
      guard let drop = renderer?.behavior.drop,
        let resolved = resolveDrop(of: ids, onto: item, childIndex: childIndex, copying: copying)
      else {
        dragTracker.recordDrop(performed: false, operation: copying ? .copy : .move)
        return false
      }
      let performed = drop.perform(resolved.proposal, resolved.operation)
      dragTracker.recordDrop(performed: performed, operation: resolved.operation)
      return performed
    }

    private func target(item: Any?, childIndex: Int) -> OutlineDropTarget<ID> {
      let parent = id(of: item)
      return childIndex == NSOutlineViewDropOnItemIndex
        ? OutlineDropTarget(parent: parent, placement: .onto)
        : .insert(into: parent, at: childIndex)
    }

    /// The elements of this outline that are being dragged on `pasteboard`, in pasteboard order.
    func draggedIDs(on pasteboard: NSPasteboard) -> [ID] {
      draggedIDs(in: pasteboard.pasteboardItems ?? [])
    }

    /// Resolves this outline's private drag tokens without depending on a pasteboard server.
    func draggedIDs(in items: [NSPasteboardItem]) -> [ID] {
      items.compactMap { item in
        item.string(forType: Self.draggedRowType).flatMap { draggedIDsByToken[$0] }
      }
    }

    // MARK: NSOutlineViewDelegate

    func outlineView(
      _ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any
    ) -> NSView? {
      guard let id = id(of: item), let content = rowContent(for: id) else { return nil }
      let cell =
        outlineView.makeView(withIdentifier: HostingCellView.reuseIdentifier, owner: nil)
        as? HostingCellView ?? HostingCellView()
      configure(cell, for: id, content: content)
      return cell
    }

    func outlineView(
      _ outlineView: NSOutlineView,
      selectionIndexesForProposedSelection proposedSelectionIndexes: IndexSet
    ) -> IndexSet {
      guard let renderer else { return [] }
      if case .none = renderer.selection { return [] }
      let selectable = proposedSelectionIndexes.filteredIndexSet { row in
        guard let id = id(of: outlineView.item(atRow: row)) else { return false }
        return renderer.behavior.canSelect(id, in: tree)
      }
      // A click on an unselectable row, such as a section header, proposes only that row. It
      // must leave the selection alone rather than clear it.
      guard selectable.isEmpty, !proposedSelectionIndexes.isEmpty else { return selectable }
      return outlineView.selectedRowIndexes
    }

    func outlineView(
      _ outlineView: NSOutlineView, typeSelectStringFor tableColumn: NSTableColumn?, item: Any
    ) -> String? {
      typeSelectText(for: id(of: item))
    }

    /// The text that type select matches for an element, or `nil` to skip its row: without the
    /// host's text, and for rows that cannot be selected.
    func typeSelectText(for id: ID?) -> String? {
      guard let renderer, let text = renderer.behavior.typeSelectText,
        let id, let element = tree.element(id), renderer.behavior.canSelect(id, in: tree)
      else { return nil }
      if case .none = renderer.selection { return nil }
      return text(element)
    }

    // MARK: Row heights

    /// The measured heights of content-sized rows, with the width, row size and content key they
    /// were measured for.
    private var contentHeights:
      [ID: (width: CGFloat, style: NSTableView.RowSizeStyle, key: AnyHashable?, height: CGFloat)] =
        [:]
    /// How many times rows were measured, for tests.
    private(set) var measurementCount = 0
    /// The width each content-sized row's cell reported last.
    private var contentWidths: [ID: CGFloat] = [:]
    /// Measures row content off screen.
    private lazy var sizingHost = NSHostingView(rootView: AnyView(EmptyView()))

    func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
      guard let id = id(of: item), let minimum = contentMinimumHeight(of: id) else {
        return outlineView.rowHeight
      }
      return contentHeight(of: id, minimum: minimum, in: outlineView)
    }

    /// The minimum height of a content-sized row, or `nil` for native rows.
    private func contentMinimumHeight(of id: ID) -> CGFloat? {
      guard let renderer, let element = tree.element(id),
        case .content(let minimum) = renderer.behavior.sizing(of: element)
      else { return nil }
      return minimum
    }

    /// The row height for content-sized rows: the content measured for the width its cell has, and
    /// at least the minimum for the whole row including the spacing between rows.
    private func contentHeight(of id: ID, minimum: CGFloat, in outlineView: NSOutlineView)
      -> CGFloat
    {
      let measured: CGFloat
      if let cached = contentHeights[id], isCurrent(cached, for: id, in: outlineView) {
        measured = cached.height
      } else {
        let width = contentWidths[id] ?? estimatedContentWidth(of: id, in: outlineView)
        let style = outlineView.effectiveRowSizeStyle
        measured = measure(id, width: width, style: style)
        contentHeights[id] = (width, style, contentKey(of: id), measured)
      }
      return max(minimum - outlineView.intercellSpacing.height, measured, 1)
    }

    /// Whether a measured height still holds: measured for the row's current width, row size and
    /// content key.
    private func isCurrent(
      _ measurement: (
        width: CGFloat, style: NSTableView.RowSizeStyle, key: AnyHashable?, height: CGFloat
      ),
      for id: ID, in outlineView: NSOutlineView
    ) -> Bool {
      measurement.width == (contentWidths[id] ?? estimatedContentWidth(of: id, in: outlineView))
        && measurement.style == outlineView.effectiveRowSizeStyle
        && measurement.key == contentKey(of: id)
    }

    /// The width of a row's content before its cell has been laid out.
    private func estimatedContentWidth(of id: ID, in outlineView: NSOutlineView) -> CGFloat {
      let level = CGFloat(tree.ancestors(of: id).count)
      let width = outlineView.tableColumns.first?.width ?? outlineView.bounds.width
      return max(40, width - (level + 1) * outlineView.indentationPerLevel - 8)
    }

    /// What a row's measured content depends on: the host's key and the outline's own state of
    /// the row. `nil` without a host key, when only measuring tells whether the content changed.
    private func contentKey(of id: ID) -> AnyHashable? {
      guard let renderer, let element = tree.element(id),
        let hostKey = renderer.behavior.rowContentKey?(element) ?? nil
      else { return nil }
      return AnyHashable(
        MeasuredContentKey(
          host: hostKey,
          isRenaming: renderer.behavior.renaming?.renaming.wrappedValue == id,
          sectionTitle: renderer.behavior.sectionTitle(of: id, in: tree),
          locale: locale.identifier))
    }

    private func measure(_ id: ID, width: CGFloat, style: NSTableView.RowSizeStyle) -> CGFloat {
      guard let content = rowContent(for: id) else { return 0 }
      measurementCount += 1
      sizingHost.rootView = AnyView(
        HostingCellView.decorated(
          AnyView(content.id(id)), fontSize: HostingCellView.fontSize(for: style), emphasized: false
        )
        .frame(width: width)
        .fixedSize(horizontal: false, vertical: true))
      return sizingHost.fittingSize.height.rounded(.up)
    }

    /// A cell reported its width; its row is measured again when the width changed.
    private func contentWidthChanged(_ width: CGFloat, of id: ID) {
      guard contentWidths[id] != width else { return }
      contentWidths[id] = width
      noteHeightChange(of: [id])
    }

    /// Measures the content-sized rows with views again after an update, whose content may have
    /// changed, and lets AppKit lay out the ones whose height differs. Rows with a content key
    /// keep their height while the key, width and row size are unchanged.
    ///
    /// Rows without a view are not measured here: AppKit asks for a row's height only when it
    /// needs it, so their stale heights are only noted, and `contentHeight(of:minimum:in:)`
    /// measures them when AppKit asks. Measuring every row made an update of a long list take a
    /// second.
    private func remeasureContentRows() {
      contentHeights = contentHeights.filter { tree.contains($0.key) }
      contentWidths = contentWidths.filter { tree.contains($0.key) }
      guard let outlineView, renderer?.behavior.rowSizing != nil else { return }
      let loaded = loadedRows(of: outlineView)
      var changed = IndexSet()
      for row in 0..<outlineView.numberOfRows {
        guard let id = id(of: outlineView.item(atRow: row)),
          let minimum = contentMinimumHeight(of: id)
        else {
          continue
        }
        let cached = contentHeights[id]
        // Without a key, only measuring tells whether the content changed.
        if cached?.key == nil { contentHeights[id] = nil }
        if loaded.contains(row) {
          _ = contentHeight(of: id, minimum: minimum, in: outlineView)
          if contentHeights[id]?.height != cached?.height { changed.insert(row) }
        } else if let cached, cached.key != nil, isCurrent(cached, for: id, in: outlineView) {
          continue
        } else {
          changed.insert(row)
        }
      }
      noteHeightChange(ofRows: changed)
    }

    private func noteHeightChange(of ids: [ID]) {
      guard let outlineView else { return }
      var rows = IndexSet()
      for id in ids {
        let row = outlineView.row(forItem: box(for: id))
        if row >= 0 { rows.insert(row) }
      }
      noteHeightChange(ofRows: rows)
    }

    private func noteHeightChange(ofRows rows: IndexSet) {
      guard let outlineView, !rows.isEmpty else { return }
      NSAnimationContext.runAnimationGroup { context in
        context.duration = 0
        outlineView.noteHeightOfRows(withIndexesChanged: rows)
      }
    }

    func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool {
      guard let renderer, let id = id(of: item) else { return false }
      return renderer.behavior.sectionTitle(of: id, in: tree) != nil
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
      guard !isApplyingUpdate, let renderer, let outlineView else { return }
      hierarchyReveal.cancel()
      let ids = outlineView.selectedRowIndexes.compactMap { id(of: outlineView.item(atRow: $0)) }
      // Collapsing a container deselects the rows it hides. Those elements stay selected, as on
      // iOS, and their rows appear selected again once the container opens.
      let selected = selectedIDs(in: renderer.selection)
      let deselected = selected.subtracting(ids).filter(tree.contains)
      if !deselected.isEmpty, Set(ids).isSubset(of: selected),
        deselected.allSatisfy({ outlineView.row(forItem: box(for: $0)) < 0 })
      {
        return
      }
      reveal.userSelected(Set(ids))
      cancelRenameRestart()
      switch renderer.selection {
      case .none:
        break
      case .single(let binding):
        if binding.wrappedValue != ids.first { binding.wrappedValue = ids.first }
      case .multiple(let binding):
        let selected = Set(ids)
        if binding.wrappedValue != selected { binding.wrappedValue = selected }
      }
    }

    func outlineViewItemDidExpand(_ notification: Notification) {
      if !isApplyingUpdate && !isSpringLoading { hierarchyReveal.cancel() }
      guard let renderer, let outlineView, let id = expandedOrCollapsedID(in: notification)
      else { return }
      if !isApplyingUpdate, !isSpringLoading, !renderer.expansion.contains(id) {
        renderer.expansion.insert(id)
      }
      // Items expanded in a batch report here too; the batch covers their descendants and the
      // selection.
      guard !isRestoringExpansion else { return }
      // Restore the expansion of descendants that were expanded while this item was collapsed.
      let expanded = renderer.expansion
      batchingExpansion(in: outlineView) {
        expandDescendants(of: id, in: expanded, outlineView: outlineView)
      }
      // Rows of selected elements that were hidden while the item was collapsed.
      applySelection(selectedIDs(in: renderer.selection))
    }

    /// Changes the expansion of many items as one batch of row updates, which AppKit applies far
    /// faster than separate changes. AppKit reports each change synchronously; while the batch
    /// runs, those notifications neither write to the bindings nor restore descendants, which
    /// `expandDescendants(of:in:outlineView:)` does in a loop.
    private func batchingExpansion(in outlineView: NSOutlineView, _ body: () -> Void) {
      let wasApplying = isApplyingUpdate
      isApplyingUpdate = true
      isRestoringExpansion = true
      outlineView.beginUpdates()
      defer {
        outlineView.endUpdates()
        isApplyingUpdate = wasApplying
        isRestoringExpansion = false
      }
      body()
    }

    /// Expands the descendants of the expanded item `id` that `expanded` contains. One loop walks
    /// the subtree: expanding each child from its parent's notification would nest one call per
    /// level and overflow the stack on deep trees.
    private func expandDescendants(
      of id: ID, in expanded: Set<ID>, outlineView: NSOutlineView
    ) {
      var pending = tree.children(of: id).filter(expanded.contains).reversed() as [ID]
      while let child = pending.popLast() {
        outlineView.expandItem(box(for: child))
        pending.append(contentsOf: tree.children(of: child).filter(expanded.contains).reversed())
      }
    }

    func outlineViewItemDidCollapse(_ notification: Notification) {
      if !isApplyingUpdate && !isSpringLoading { hierarchyReveal.cancel() }
      guard !isApplyingUpdate, !isSpringLoading, let renderer,
        let id = expandedOrCollapsedID(in: notification)
      else { return }
      if renderer.expansion.contains(id) {
        renderer.expansion.remove(id)
      }
    }

    // MARK: Clicks and keys

    func canReorder(_ id: ID, direction: OutlineReorderDirection) -> Bool {
      guard let renderer else { return false }
      return renderer.behavior.reorderingProposal(
        for: id, direction: direction, tree: tree, expanded: renderer.expansion) != nil
    }

    /// Attach actions to the native cell, which owns AppKit's row accessibility representation.
    private func reorderingActions(for id: ID) -> [NSAccessibilityCustomAction] {
      let siblingActions = [OutlineReorderDirection.up, .down].compactMap {
        direction -> NSAccessibilityCustomAction? in
        guard canReorder(id, direction: direction) else { return nil }
        let name =
          direction == .up
          ? outlineLocalized("Move Up", locale: locale)
          : outlineLocalized("Move Down", locale: locale)
        return NSAccessibilityCustomAction(name: name) { [weak self] in
          self?.reorder(id, direction: direction) ?? false
        }
      }
      let hierarchyActions = OutlineHierarchyDirection.allCases.compactMap {
        direction -> NSAccessibilityCustomAction? in
        guard canMoveHierarchy(id, direction: direction) else { return nil }
        return NSAccessibilityCustomAction(
          name: outlineLocalized(direction.titleKey, locale: locale)
        ) { [weak self] in
          self?.moveHierarchy(id, direction: direction) ?? false
        }
      }
      return siblingActions + hierarchyActions
    }

    func canMoveHierarchy(_ id: ID, direction: OutlineHierarchyDirection) -> Bool {
      guard let renderer else { return false }
      return renderer.behavior.hierarchyProposal(
        for: id, direction: direction, tree: tree, expanded: renderer.expansion,
        readsLiveData: false) != nil
    }

    @discardableResult func moveHierarchy(_ id: ID, direction: OutlineHierarchyDirection) -> Bool {
      guard let renderer, let outlineView, let drop = renderer.behavior.drop,
        let proposal = renderer.behavior.hierarchyProposal(
          for: id, direction: direction, tree: tree, expanded: renderer.expansion)
      else { return false }
      let selected = selectedIDs(in: renderer.selection)
      let focused = (outlineView as? SnagOutlineView)?.ownsKeyboardFocus == true
      guard drop.perform(proposal, .move) else { return false }
      hierarchyReveal.record(proposal, selection: selected, focused: focused)
      return true
    }

    func handleHierarchyShortcut(_ direction: OutlineHierarchyDirection) -> Bool {
      guard let renderer, renderer.behavior.canMoveHierarchy != nil,
        renderer.behavior.hierarchyKeyboardShortcuts
      else { return false }
      let selected = selectedIDs(in: renderer.selection)
      if selected.count == 1, let id = selected.first, let outlineView,
        outlineView.row(forItem: box(for: id)) >= 0
      {
        _ = moveHierarchy(id, direction: direction)
      }
      return true
    }

    @discardableResult func reorder(_ id: ID, direction: OutlineReorderDirection) -> Bool {
      guard let renderer else { return false }
      return renderer.behavior.reorder(
        id, direction: direction, tree: tree, expanded: renderer.expansion)
    }

    @discardableResult func reorderSelection(_ direction: OutlineReorderDirection) -> Bool {
      guard let renderer else { return false }
      let selected = selectedIDs(in: renderer.selection)
      guard selected.count == 1, let id = selected.first,
        let outlineView, outlineView.row(forItem: box(for: id)) >= 0
      else { return false }
      return reorder(id, direction: direction)
    }

    /// A disabled move must not fall through to AppKit's different modified-arrow navigation.
    func handleReorderShortcut(_ direction: OutlineReorderDirection) -> Bool {
      guard renderer?.behavior.canReorder != nil else { return false }
      hierarchyReveal.cancel()
      _ = reorderSelection(direction)
      return true
    }

    /// Enters the first child of an expanded container with the forward arrow, and returns to
    /// the parent of a collapsed row or leaf with the backward arrow, as on iPad. Expanding and
    /// collapsing stay with AppKit, so the behavior doesn't depend on the macOS version.
    func handleHorizontalArrow(forward: Bool) -> Bool {
      hierarchyReveal.cancel()
      guard let renderer, let outlineView, outlineView.selectedRowIndexes.count == 1,
        let id = id(of: outlineView.item(atRow: outlineView.selectedRow))
      else { return false }
      let isExpanded = outlineView.isItemExpanded(box(for: id))
      let target: ID?
      if forward {
        guard isExpanded else { return false }
        target = tree.children(of: id).first
      } else {
        guard !isExpanded || tree.children(of: id).isEmpty else { return false }
        target = tree.parent(of: id)
      }
      guard let target, renderer.behavior.canSelect(target, in: tree) else { return false }
      let row = outlineView.row(forItem: box(for: target))
      guard row >= 0 else { return false }
      outlineView.selectRowIndexes([row], byExtendingSelection: false)
      outlineView.scrollRowToVisible(row)
      return true
    }

    /// The elements an action on `id` applies to: the selection if `id` is part of it, otherwise
    /// `id` alone. Selected elements that the data no longer contains are left out.
    private func activatedIDs(for id: ID) -> Set<ID> {
      guard let renderer else { return [id] }
      let selected = selectedIDs(in: renderer.selection)
      return selected.contains(id) ? selected.filter(tree.contains) : [id]
    }

    private func handleClick() {
      guard let outlineView else { return }
      let location = NSApp.currentEvent.map { outlineView.convert($0.locationInWindow, from: nil) }
      handleClick(onRow: outlineView.clickedRow, at: location)
    }

    /// Toggles an unselectable container that was clicked, after the double-click interval when
    /// the outline has a primary action.
    ///
    /// - Parameter location: The click in the outline's coordinates, if known; clicks on the
    ///   disclosure triangle are left to AppKit.
    func handleClick(onRow row: Int, at location: NSPoint?) {
      hierarchyReveal.cancel()
      guard let renderer, let outlineView else { return }
      guard row >= 0, let id = id(of: outlineView.item(atRow: row)) else { return }
      if renderer.behavior.renaming?.renaming.wrappedValue != id {
        (outlineView as? SnagOutlineView)?.takeKeyboardFocusForRowClick(at: location)
      }
      // AppKit toggles a section header on a click anywhere in it; toggling again would undo it.
      guard renderer.behavior.sectionTitle(of: id, in: tree) == nil,
        !renderer.behavior.canSelect(id, in: tree), !tree.children(of: id).isEmpty
      else { return }

      // The disclosure triangle toggles on its own; do not toggle a second time.
      if let location, outlineView.frameOfOutlineCell(atRow: row).contains(location) { return }

      guard renderer.behavior.primaryAction != nil else {
        toggle(id)
        return
      }
      let delay = doubleClickDelayOverride ?? .seconds(NSEvent.doubleClickInterval)
      deferred.schedule(.toggle, after: delay) { [weak self] in self?.toggle(id) }
    }

    private func handleDoubleClick() {
      guard let outlineView else { return }
      handleDoubleClick(onRow: outlineView.clickedRow)
    }

    /// Runs the primary action for a double-clicked row and cancels a pending toggle.
    func handleDoubleClick(onRow row: Int) {
      deferred.cancel(.toggle)
      guard let primaryAction = renderer?.behavior.primaryAction, let outlineView else { return }
      guard row >= 0, let id = id(of: outlineView.item(atRow: row)) else { return }
      primaryAction(activatedIDs(for: id))
    }

    /// Makes the outline the first responder again after renaming ended with the keyboard;
    /// otherwise no view keeps the focus, the selection turns gray, and Return no longer reaches
    /// the outline.
    private func takeFocusBack() {
      // After SwiftUI has removed the text field, which would otherwise keep the focus.
      deferred.schedule(.focusReturn) { [weak self] in
        guard let self, let outlineView = self.outlineView,
          self.renderer?.behavior.renaming?.renaming.wrappedValue == nil
        else { return }
        outlineView.window?.makeFirstResponder(outlineView)
      }
    }

    /// Renames the selected row, as in the Finder, or runs the primary action for the selection;
    /// returns whether it handled the key press.
    func handleReturn() -> Bool {
      hierarchyReveal.cancel()
      cancelRenameRestart()
      guard let renderer else { return false }
      let selected = selectedIDs(in: renderer.selection)
      if selected.count == 1, let id = selected.first, let outlineView,
        outlineView.row(forItem: box(for: id)) >= 0
      {
        switch renderer.behavior.startRenaming(id, in: tree) {
        case .started:
          return true
        case .restarting:
          renameRestart.request(id)
          return true
        case .refused:
          break
        }
      }
      return handlePrimaryAction()
    }

    /// A stuck rename that starts over after the next update; see `handleReturn()`.
    private let renameRestart = OutlineRenameRestart<ID>()

    func renameRestartSettled() async { await renameRestart.settled() }

    private func cancelRenameRestart() {
      renameRestart.cancel()
    }

    private func canRestartRenaming(_ id: ID) -> Bool {
      guard let renderer, let renaming = renderer.behavior.renaming,
        renaming.renaming.wrappedValue == nil,
        selectedIDs(in: renderer.selection) == [id], let element = tree.element(id),
        let outlineView, outlineView.row(forItem: box(for: id)) >= 0
      else { return false }
      return renaming.canRename(element)
    }

    /// Names the element of a restarted rename again, once an update has shown its row without
    /// the text field.
    private func restartPendingRename() {
      renameRestart.update(
        canRestart: { [weak self] id in self?.canRestartRenaming(id) ?? false },
        restart: { [weak self] id in
          guard let self else { return }
          self.renameOwnership.invalidate()
          self.renderer?.behavior.renaming?.renaming.wrappedValue = id
        })
    }

    /// Runs the host's delete action for the selected rows that remain; returns whether it ran.
    func handleDelete() -> Bool {
      guard let renderer, let delete = renderer.behavior.deleteAction else { return false }
      let selected = selectedIDs(in: renderer.selection).filter(tree.contains)
      guard !selected.isEmpty else { return false }
      hierarchyReveal.cancel()
      cancelRenameRestart()
      delete(selected)
      return true
    }

    /// Runs the primary action independently of the Return-to-rename behavior.
    func handlePrimaryAction() -> Bool {
      hierarchyReveal.cancel()
      cancelRenameRestart()
      guard let renderer else { return false }
      // Removed elements can stay selected; the action applies to the ones that remain.
      let selected = selectedIDs(in: renderer.selection).filter(tree.contains)
      guard let primaryAction = renderer.behavior.primaryAction, !selected.isEmpty else {
        return false
      }
      primaryAction(selected)
      return true
    }

    private func toggle(_ id: ID) {
      guard let outlineView else { return }
      let item = box(for: id)
      if outlineView.isItemExpanded(item) {
        outlineView.animator().collapseItem(item)
      } else {
        outlineView.animator().expandItem(item)
      }
    }

    /// Reads the item from an expansion notification; AppKit documents the key as `"NSObject"`.
    private func expandedOrCollapsedID(in notification: Notification) -> ID? {
      id(of: notification.userInfo?["NSObject"])
    }
  }

  extension OutlineDropOperation {
    /// The matching AppKit drag operation.
    var dragOperation: NSDragOperation {
      switch self {
      case .move: .move
      case .copy: .copy
      }
    }
  }
  /// The parts a measured row height depends on, when the host names its content's key.
  private struct MeasuredContentKey: Hashable {
    let host: AnyHashable
    let isRenaming: Bool
    let sectionTitle: String?
    let locale: String
  }
#endif
