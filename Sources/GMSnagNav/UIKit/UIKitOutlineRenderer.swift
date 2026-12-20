#if os(iOS)
  import SwiftUI
  import UIKit

  /// Renders an outline with a native `UICollectionView` list, the iOS counterpart of
  /// `NSOutlineView`.
  ///
  /// The host's bindings stay the source of truth. Every update applies the latest snapshot,
  /// expansion and selection; UIKit's diffable data source animates the difference. User
  /// interaction writes back into the bindings.
  struct UIKitOutlineRenderer<Element: Identifiable, RowContent: View>: UIViewRepresentable
  where Element.ID: Sendable {
    typealias ID = Element.ID

    let tree: OutlineTree<Element>
    let selection: OutlineSelection<ID>
    @Binding var expansion: Set<ID>
    var behavior: OutlineBehavior<Element>
    let appearance: OutlineAppearance
    var springLoading = SpringLoadingBehavior.automatic
    /// The level this renderer shows in a drill-down stack; `nil` for the whole tree.
    var level: OutlineLevelPresentation<ID>?
    /// Shared by the levels of one drill-down stack, so a drag can continue in a pushed level.
    var dragContext: OutlineDragContext<ID>?
    /// The refresh action of the outline, for drill-down levels: SwiftUI does not pass it on to
    /// the destinations of a navigation stack. A level's own `refreshable(action:)` wins.
    var inheritedRefresh: RefreshAction?
    let rowContent: (Element) -> RowContent

    func makeCoordinator() -> UIKitOutlineCoordinator<Element, RowContent> {
      UIKitOutlineCoordinator()
    }

    func makeUIView(context: Context) -> UICollectionView {
      let collectionView = SnagCollectionView(
        frame: .zero,
        collectionViewLayout: UIKitOutlineCoordinator<Element, RowContent>.layout(
          for: appearance.style, isLevel: level != nil))
      collectionView.backgroundColor = .clear
      context.coordinator.attach(to: collectionView)
      context.coordinator.update(
        with: self, layoutDirection: context.environment.layoutDirection,
        dynamicTypeSize: context.environment.dynamicTypeSize, locale: context.environment.locale)
      context.coordinator.refresh.update(
        refreshAction: context.environment.refresh ?? inheritedRefresh,
        isEnabled: behavior.activeEditing == nil)
      return collectionView
    }

    func updateUIView(_ collectionView: UICollectionView, context: Context) {
      context.coordinator.update(
        with: self, layoutDirection: context.environment.layoutDirection,
        dynamicTypeSize: context.environment.dynamicTypeSize, locale: context.environment.locale)
      // `refreshable(action:)` of the host, or of a drill-down level.
      context.coordinator.refresh.update(
        refreshAction: context.environment.refresh ?? inheritedRefresh,
        isEnabled: behavior.activeEditing == nil)
    }

    static func dismantleUIView(
      _ view: UICollectionView, coordinator: UIKitOutlineCoordinator<Element, RowContent>
    ) {
      coordinator.detach()
    }
  }

  /// Data source owner and delegate of the collection view; translates between UIKit and the
  /// host's bindings.
  @MainActor
  final class UIKitOutlineCoordinator<Element: Identifiable, RowContent: View>: NSObject,
    UICollectionViewDelegate, UICollectionViewDragDelegate, UICollectionViewDropDelegate
  where Element.ID: Sendable {
    typealias ID = Element.ID
    typealias Renderer = UIKitOutlineRenderer<Element, RowContent>

    private(set) weak var collectionView: UICollectionView?
    private var dataSource: UICollectionViewDiffableDataSource<Int, ID>?
    private var renderer: Renderer?
    private let renameOwnership = OutlineRenameOwnership<ID>()
    /// Pull to refresh, driven by SwiftUI's refresh action.
    let refresh = OutlineRefresh()
    private var tree = OutlineTree<Element>([], children: { _ in nil })
    private var appliedStyle: SnagOutlineStyle?
    private var appliedIsLevel = false
    private var hasLoaded = false
    /// Set while the coordinator changes the collection view itself, so UIKit's callbacks for
    /// those changes are not mistaken for user interaction and written back into the bindings.
    private var isApplyingUpdate = false
    /// Headers may receive focus without entering the host's selection.
    private(set) var focusedItemID: ID?
    private var lastAppliedSelection: Set<ID> = []
    private var layoutDirection = LayoutDirection.leftToRight
    private var dynamicTypeSizeOverride: DynamicTypeSize?
    private var locale = Locale.current

    /// A list layout in the style's appearance, asking `swipeActions` for each row's swipe
    /// actions at the leading and trailing edge.
    static func layout(
      for style: SnagOutlineStyle, isLevel: Bool = false,
      swipeActions: ((IndexPath, HorizontalEdge) -> UISwipeActionsConfiguration?)? = nil
    ) -> UICollectionViewCompositionalLayout {
      // A drill-down level is a plain list, like a folder in the Files app on iPhone; a sidebar
      // list belongs next to a detail column. Plain rows also suit the clear background, which
      // would hide the cards of an inset grouped list in light mode only.
      let appearance: UICollectionLayoutListConfiguration.Appearance =
        switch style {
        case .automatic: isLevel ? .plain : .sidebar
        case .sidebar: .sidebar
        case .plain: .plain
        }
      var configuration = UICollectionLayoutListConfiguration(appearance: appearance)
      configuration.backgroundColor = .clear
      if isLevel {
        // The navigation bar ends the level at the top, as in the Files app: no line above the
        // first row.
        configuration.itemSeparatorHandler = { indexPath, separator in
          var separator = separator
          if indexPath.item == 0 { separator.topSeparatorVisibility = .hidden }
          return separator
        }
      }
      if let swipeActions {
        configuration.leadingSwipeActionsConfigurationProvider = { swipeActions($0, .leading) }
        configuration.trailingSwipeActionsConfigurationProvider = { swipeActions($0, .trailing) }
      }
      return UICollectionViewCompositionalLayout.list(using: configuration)
    }

    /// Connects the coordinator to a collection view as its data source owner and delegate.
    func attach(to collectionView: UICollectionView) {
      self.collectionView = collectionView
      refresh.attach(to: collectionView)
      collectionView.allowsSelectionDuringEditing = true
      collectionView.allowsMultipleSelectionDuringEditing = true
      collectionView.delegate = self
      collectionView.dragDelegate = self
      collectionView.dropDelegate = self
      collectionView.allowsFocus = true
      collectionView.selectionFollowsFocus = true
      if let collectionView = collectionView as? SnagCollectionView {
        collectionView.canHandleKeyboardAction = { [weak self] action in
          self?.canHandleKeyboardAction(action) ?? false
        }
        collectionView.onKeyboardAction = { [weak self] action in
          self?.handleKeyboardAction(action)
        }
      }

      let registration = UICollectionView.CellRegistration<UICollectionViewListCell, ID> {
        [weak self] cell, _, id in
        self?.configure(cell, for: id)
      }
      let dataSource = UICollectionViewDiffableDataSource<Int, ID>(
        collectionView: collectionView
      ) { collectionView, indexPath, id in
        collectionView.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: id)
      }
      dataSource.sectionSnapshotHandlers.willExpandItem = { [weak self] id in
        self?.userChangedExpansion(of: id, expanded: true)
      }
      dataSource.sectionSnapshotHandlers.willCollapseItem = { [weak self] id in
        self?.userChangedExpansion(of: id, expanded: false)
      }
      self.dataSource = dataSource
    }

    // MARK: Updates

    /// Applies a new snapshot, expansion and selection to the collection view.
    func update(
      with renderer: Renderer, layoutDirection: LayoutDirection = .leftToRight,
      dynamicTypeSize: DynamicTypeSize = .large, locale: Locale = .current
    ) {
      let interval = outlineSignposter.beginInterval(
        "Update", id: outlineSignposter.makeSignpostID(), "\(renderer.tree.count) elements")
      defer { outlineSignposter.endInterval("Update", interval) }
      var renderer = renderer
      renderer.behavior.renaming?.ownership = renameOwnership
      renameOwnership.update(renderer.behavior.renaming?.renaming.wrappedValue)
      let oldTree = tree
      self.renderer = renderer
      dragTracker.report = renderer.behavior.dragEvents
      self.layoutDirection = layoutDirection
      self.locale = locale
      self.dynamicTypeSize = dynamicTypeSize
      (collectionView as? SnagCollectionView)?.handlesReorderShortcuts =
        renderer.behavior.canReorder != nil
      (collectionView as? SnagCollectionView)?.handlesHierarchyShortcuts =
        renderer.behavior.canMoveHierarchy != nil && renderer.behavior.hierarchyKeyboardShortcuts
      (collectionView as? SnagCollectionView)?.outlineLocale = locale
      // Keep UIKit's live trait environment when the host uses the system size. Only forward
      // an explicit SwiftUI override; fixing every row to the initial size blocks trait changes.
      // An unattached collection view still reports an unspecified size, so compare with the
      // application's system preference instead of accidentally freezing rows during creation.
      let nativeSize = DynamicTypeSize(UIApplication.shared.preferredContentSizeCategory) ?? .large
      dynamicTypeSizeOverride = dynamicTypeSize == nativeSize ? nil : dynamicTypeSize
      renderer.behavior.reportDuplicateIDs(in: renderer.tree, previous: tree)
      tree = renderer.tree
      if let focusedItemID, !tree.contains(focusedItemID) { self.focusedItemID = nil }
      dropCache.removeAll()
      // The host's change can change the rows shown; the next hover position reads them again.
      dragRows = nil
      guard let collectionView, dataSource != nil else { return }
      collectionView.semanticContentAttribute =
        layoutDirection == .rightToLeft ? .forceRightToLeft : .forceLeftToRight
      (collectionView as? SnagCollectionView)?.outlineLayoutDirection =
        layoutDirection == .rightToLeft ? .rightToLeft : .leftToRight

      isApplyingUpdate = true
      defer { isApplyingUpdate = false }

      if appliedStyle != renderer.appearance.style || appliedIsLevel != (renderer.level != nil) {
        // Also on the first update: the layout from `makeUIView` cannot reach the coordinator for
        // swipe actions yet.
        collectionView.setCollectionViewLayout(
          Self.layout(for: renderer.appearance.style, isLevel: renderer.level != nil) {
            [weak self] indexPath, edge in
            self?.swipeActionsConfiguration(at: indexPath, edge: edge)
          },
          animated: false)
        appliedStyle = renderer.appearance.style
        appliedIsLevel = renderer.level != nil
      }
      switch renderer.selection {
      case .none, .single: collectionView.allowsMultipleSelection = false
      case .multiple: collectionView.allowsMultipleSelection = true
      }
      let editing = renderer.behavior.activeEditing
      if collectionView.isEditing != (editing != nil) {
        // UIKit shows the selection circles; the selection is applied again below.
        collectionView.isEditing = editing != nil
      }
      // With a native menu — or none — UIKit shares the long press between dragging and the menu.
      // A SwiftUI menu lives in the hosted row, so the row starts drags itself, next to its menu;
      // the collection view's own drag would win the long press and hide that menu.
      collectionView.dragInteractionEnabled =
        renderer.behavior.canDrag != nil && !rowsDragThemselves

      // Building the snapshot costs as much as the rows shown, so only a change builds one.
      if !hasLoaded || !tree.hasSameStructure(as: oldTree) || appliedExpansion != displayedExpansion
      {
        outlineSignposter.withIntervalSignpost(
          "Snapshot", id: outlineSignposter.makeSignpostID()
        ) {
          applySnapshot(animatingDifferences: hasLoaded)
        }
      }
      hasLoaded = true
      synchronizeSpringLoading()
      refreshVisibleCells()
      let selected = selectedIDs(in: renderer.selection)
      if let editing {
        // The rows selected for editing replace the normal selection on screen; the normal
        // selection returns when editing ends.
        applySelection(editing.selection.wrappedValue)
        pruneEditingSelection()
      } else {
        if selected != lastAppliedSelection, selected.count == 1 {
          focusedItemID = selected.first
        }
        lastAppliedSelection = selected
        applySelection(selected)
        reveal.hostSelected(
          selected, in: tree, expansion: renderer.$expansion,
          reveals: renderer.behavior.revealsSelection
            && renderer.behavior.navigation?.request.wrappedValue == nil)
        scrollToRevealedElement()
      }
      navigation.update(renderer.behavior.navigation) { [weak self] request in
        self?.navigate(request) ?? .outlineUnavailable
      }
      // Moved elements stay in their level; there is no expansion to open for them.
      if renderer.level == nil {
        hierarchyReveal.update(
          tree: tree, previous: oldTree, selection: selected,
          navigationPending: renderer.behavior.navigation?.request.wrappedValue != nil
        ) { [weak self] request in self?.revealHierarchy(request) }
      }
    }

    /// Reveals elements the host selects; see `outlineRevealsSelection(_:)`.
    private let reveal = OutlineSelectionReveal<ID>()
    private let navigation = OutlineNavigationDriver<ID>()
    private let hierarchyReveal = OutlineHierarchyReveal<ID>()
    /// The focus return after renaming and the pruning of the editing selection.
    private let deferred = OutlineDeferredEffects<OutlineDeferredEffect>()

    func selectionRevealSettled() async { await reveal.settled() }
    func navigationSettled() async { await navigation.settled() }
    func hierarchySettled() async { await hierarchyReveal.settled() }
    /// Finishes once every pending deferred effect has run or was cancelled, for tests.
    func deferredEffectsSettled() async { await deferred.settled() }

    func detach() {
      refresh.cancel()
      reveal.cancel()
      renameOwnership.invalidate()
      hierarchyReveal.cancel()
      navigation.cancel()
      endSpringLoading()
      // The levels of a drill-down stack share the drag, which goes on in the others.
      // SwiftUI detaches during an update, so the host hears of the end just after it.
      if renderer?.dragContext == nil { ownDragContext.tracker.endOutsideUpdate() }
      deferred.cancelAll()
      renderer = nil
      collectionView = nil
    }

    private func revealHierarchy(_ request: OutlineHierarchyReveal<ID>.Request) {
      guard let renderer, let collectionView, let dataSource,
        renderer.behavior.navigation?.request.wrappedValue == nil,
        renderer.behavior.renaming?.renaming.wrappedValue == nil,
        selectedIDs(in: renderer.selection) == request.selection,
        tree.contains(request.source), tree.parent(of: request.source) == request.parent
      else { return }
      let keepsFocus = request.preservesKeyboardFocus && collectionView.isFirstResponder
      isApplyingUpdate = true
      defer { isApplyingUpdate = false }
      renderer.expansion.formUnion(tree.ancestors(of: request.source))
      applySnapshot(animatingDifferences: false)
      applySelection(request.selection)
      collectionView.layoutIfNeeded()
      guard let indexPath = dataSource.indexPath(for: request.source) else { return }
      collectionView.scrollToItem(at: indexPath, at: .centeredVertically, animated: false)
      if keepsFocus {
        focusedItemID = request.source
        let followsFocus = collectionView.selectionFollowsFocus
        collectionView.selectionFollowsFocus = false
        updateNativeFocus(at: indexPath)
        collectionView.selectionFollowsFocus = followsFocus
      }
    }

    private func navigate(_ request: OutlineNavigationRequest<ID>) -> OutlineNavigationResult {
      guard let renderer, let collectionView, let dataSource else { return .outlineUnavailable }
      if let id = request.target, !tree.contains(id) { return .elementNotFound }
      guard collectionView.window != nil else { return .outlineUnavailable }
      isApplyingUpdate = true
      defer { isApplyingUpdate = false }
      if let id = request.target {
        // A level shows its elements without expanding anything; the stack opened the level.
        if renderer.level == nil {
          renderer.expansion.formUnion(tree.ancestors(of: id))
          applySnapshot(animatingDifferences: false)
        }
        applySelection(selectedIDs(in: renderer.selection))
        collectionView.layoutIfNeeded()
        guard let indexPath = dataSource.indexPath(for: id), displayedRowsContain(id) else {
          return .outlineUnavailable
        }
        reveal.didReveal()
        collectionView.scrollToItem(at: indexPath, at: .centeredVertically, animated: false)
        collectionView.layoutIfNeeded()
      }
      if request.takesFocus {
        guard renderer.behavior.renaming?.renaming.wrappedValue == nil,
          let view = collectionView as? SnagCollectionView
        else { return .focusUnavailable }
        let focusID = keyboardItemID
        let followsFocus = collectionView.selectionFollowsFocus
        collectionView.selectionFollowsFocus = false
        view.keyboardFocusTarget = focusID.flatMap { dataSource.indexPath(for: $0) }
          .flatMap { collectionView.cellForItem(at: $0) }
        defer {
          collectionView.selectionFollowsFocus = followsFocus
          view.keyboardFocusTarget = nil
        }
        guard view.takeKeyboardFocus() else { return .focusUnavailable }
        if let focusID, let indexPath = dataSource.indexPath(for: focusID) {
          updateNativeFocus(at: indexPath)
        }
        focusedItemID = focusID
        applySelection(selectedIDs(in: renderer.selection))
      }
      return .completed
    }

    /// Scrolls the element waiting to be revealed into view once its row exists.
    private func scrollToRevealedElement() {
      guard let collectionView, let id = reveal.pending,
        let indexPath = dataSource?.indexPath(for: id),
        displayedRowsContain(id)
      else { return }
      reveal.didReveal()
      guard !collectionView.indexPathsForVisibleItems.contains(indexPath) else { return }
      collectionView.scrollToItem(at: indexPath, at: .centeredVertically, animated: hasLoaded)
    }

    /// Whether the element's row is shown, i.e. all of its ancestors are expanded.
    private func displayedRowsContain(_ id: ID) -> Bool {
      if let level = renderer?.level {
        return tree.contains(id) && tree.parent(of: id) == level.container
      }
      return tree.ancestors(of: id).allSatisfy(displayedExpansion.contains)
    }

    /// The rows shown, in display order: the visible part of the tree, or the rows of the level.
    var displayedRows: [VisibleRow<ID>] {
      if let level = renderer?.level { return tree.levelRows(of: level.container) }
      return tree.visibleRows(expanded: displayedExpansion)
    }

    /// The expansion the applied snapshot shows; `nil` once UIKit expanded or collapsed a row
    /// itself, so the next update applies the host's expansion again.
    private var appliedExpansion: Set<ID>?

    /// Applies the shown part of the current tree and expansion.
    private func applySnapshot(animatingDifferences: Bool) {
      guard let dataSource else { return }
      let expansion = displayedExpansion
      dataSource.apply(
        sectionSnapshot(expanded: expansion), to: 0, animatingDifferences: animatingDifferences)
      appliedExpansion = expansion
    }

    /// The shown part of the tree as a hierarchical section snapshot: the roots and the children
    /// of expanded items whose ancestors are expanded too. UIKit animates the difference to the
    /// previous snapshot; expanding an item inserts its children.
    ///
    /// Collapsed descendants stay out: building and applying a snapshot of the whole tree took
    /// 0.7–1.8 s at 50,000 elements on every structural change, even with 20 rows shown. The
    /// outline expands and collapses rows itself, for taps, keyboards and VoiceOver, so UIKit
    /// never needs the children of a collapsed row.
    func sectionSnapshot(expanded: Set<ID>) -> NSDiffableDataSourceSectionSnapshot<ID> {
      var snapshot = NSDiffableDataSourceSectionSnapshot<ID>()
      if let level = renderer?.level {
        // One level: its elements, without the children of its containers.
        snapshot.append(tree.children(of: level.container))
        return snapshot
      }
      snapshot.append(tree.roots)
      var opened: [ID] = []
      // Display order adds each parent before its children.
      for row in tree.visibleRows(expanded: expanded) where row.isExpanded && row.childCount > 0 {
        snapshot.append(tree.children(of: row.id), to: row.id)
        opened.append(row.id)
      }
      snapshot.expand(opened)
      return snapshot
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
    /// The Dynamic Type size of the last update, for updates the outline starts itself.
    private var dynamicTypeSize = DynamicTypeSize.large

    private func updateHostValues() {
      hostValuesUpdateIsScheduled = false
      guard var renderer, collectionView != nil else { return }
      renderer.behavior = renderer.behavior.resolvingHostValues()
      update(
        with: renderer, layoutDirection: layoutDirection, dynamicTypeSize: dynamicTypeSize,
        locale: locale)
    }

    /// Shows the current content in visible cells, whose elements may have changed in place.
    ///
    /// Cells are matched to elements through the element each cell last showed, not through index
    /// paths: while a drag previews an insertion, UIKit moves cells away from their index paths.
    private func refreshVisibleCells(showing ids: Set<ID>? = nil) {
      guard let collectionView else { return }
      for case let cell as UICollectionViewListCell in collectionView.visibleCells {
        guard let id = cellElements[ObjectIdentifier(cell)], tree.contains(id),
          ids?.contains(id) ?? true
        else { continue }
        configure(cell, for: id)
      }
    }

    /// The height a row's content takes at least; with the vertical margins, rows are 52 points
    /// tall, like those of a native sidebar list, and grow with larger text.
    static var rowMinimumContentHeight: CGFloat { 32 }

    /// The space above and below a row's content. Drop indicators reach into it, to the row's edge.
    static var rowVerticalMargin: CGFloat { 10 }

    /// The element each cell currently shows, keyed by the cell's identity.
    private var cellElements: [ObjectIdentifier: ID] = [:]

    private func configure(_ cell: UICollectionViewListCell, for id: ID) {
      cellElements[ObjectIdentifier(cell)] = id
      guard let renderer, let element = tree.element(id), let node = tree.node(id) else { return }
      let children = node.children ?? []
      let isLevel = renderer.level != nil
      // A level opens containers as levels of their own: no indentation, chevron or expansion.
      let row =
        isLevel
        ? VisibleRow(
          id: id, depth: 0, parent: node.parent, index: node.index, isExpandable: false,
          isExpanded: false, childCount: 0)
        : VisibleRow(
          id: id, depth: renderer.behavior.indentationDepth(of: id, in: tree), parent: node.parent,
          index: node.index, isExpandable: node.children != nil,
          isExpanded: !children.isEmpty && displayedExpansion.contains(id),
          childCount: children.count)
      // Sections are rows of the root level, which lists them.
      let sectionTitle = isLevel ? nil : renderer.behavior.sectionTitle(of: id, in: tree)
      let behavior = renderer.behavior
      // Remember the values the row is shown with, to compare the row's own reading against.
      _ = behavior.resolvedRowState(of: element)
      // The minimum covers the whole row: the cell's vertical margins are part of it.
      let minimumContentHeight: CGFloat =
        if case .content(let minimum) = renderer.behavior.sizing(of: element) {
          max(0, minimum - 2 * Self.rowVerticalMargin)
        } else {
          Self.rowMinimumContentHeight
        }
      // The row draws its own leading chevron and indentation: UIKit places its outline
      // disclosure on the trailing edge of sidebar lists and does not indent hosted content.
      let canDrag = rowsDragThemselves && renderer.behavior.isDraggable(element)
      // SwiftUI takes a row's drag preview with the row, before any drag; without one, the row's
      // own image stays.
      let dragSummary = canDrag ? self.dragSummary(from: id) : nil
      // A native menu is shown by the collection view; only a SwiftUI menu lives in the row.
      let menu = renderer.behavior.contextMenuItems == nil ? renderer.behavior.contextMenu : nil
      let menuIDs = activatedIDs(for: id)
      let indicator = dropIndicator
      let indentation = renderer.appearance.indentation
      let togglesOnTap = !isLevel && !canSelect(id)
      let layoutDirection = self.layoutDirection
      let dynamicTypeSizeOverride = self.dynamicTypeSizeOverride
      let locale = self.locale
      let canMoveUp = canReorder(id, direction: .up)
      let canMoveDown = canReorder(id, direction: .down)
      let canIndent = canMoveHierarchy(id, direction: .indent)
      let canOutdent = canMoveHierarchy(id, direction: .outdent)
      let isEditing = renderer.behavior.activeEditing != nil
      let rowContent = renderer.rowContent(element)
      let toggle: () -> Void = { [weak self] in self?.toggle(id) }
      let readValues = { behavior.liveRowValues(of: element) }
      let valuesChanged: @MainActor (OutlineRowState) -> Void = { [weak self] state in
        self?.rowValuesChanged(state, of: id)
      }
      cell.contentConfiguration = UIHostingConfiguration {
        let content = OutlineRowValuesReader(
          read: readValues, changed: valuesChanged
        ) { values in
          OutlineRowView(
            row: row, indentation: indentation, isExpanded: row.isExpanded,
            showsDisclosure: !isLevel,
            sectionTitle: sectionTitle, badge: values.state.badge,
            accessory: sectionTitle == nil ? values.accessory : nil,
            togglesOnTap: togglesOnTap, toggle: toggle, content: rowContent
          )
        }
        .environment(\.layoutDirection, layoutDirection)
        .environment(\.locale, locale)
        .modifier(
          ReorderingAccessibility(
            canMoveUp: canMoveUp,
            canMoveDown: canMoveDown,
            move: { [weak self] direction in _ = self?.reorder(id, direction: direction) },
            canIndent: canIndent, canOutdent: canOutdent,
            moveHierarchy: { [weak self] direction in
              _ = self?.moveHierarchy(id, direction: direction)
            })
        )
        .environment(
          \.outlineRenameSession,
          isEditing
            ? nil
            : renderer.behavior.renameSession(for: id, in: tree) { [weak self] in
              self?.takeFocusBack()
            }
        )
        .frame(minHeight: minimumContentHeight)
        .modifier(RowMenu(menu: menu.map { menu in { menu(menuIDs) } }))
        .modifier(
          RowDrag(
            begin: canDrag ? { [weak self] in self?.beginDrag(from: id) } : nil,
            preview: dragSummary)
        )
        .background {
          if case .onto(id) = indicator {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
              .fill(.tint.opacity(0.25))
              .padding(.horizontal, -8)
              .padding(.vertical, 4 - Self.rowVerticalMargin)
          }
        }
        .overlay(alignment: .bottomLeading) {
          if case .line(id, true, let depth) = indicator {
            InsertionLine(indent: CGFloat(depth) * indentation)
              .offset(y: Self.rowVerticalMargin + 1)
          }
        }
        .overlay(alignment: .topLeading) {
          if case .line(id, false, let depth) = indicator {
            InsertionLine(indent: CGFloat(depth) * indentation)
              .offset(y: -Self.rowVerticalMargin - 1)
          }
        }
        if let dynamicTypeSizeOverride {
          content.environment(\.dynamicTypeSize, dynamicTypeSizeOverride)
        } else {
          content
        }
      }
      .margins(.vertical, Self.rowVerticalMargin)
      cell.indentationLevel = 0
      var accessories: [UICellAccessory] = []
      if renderer.behavior.editing != nil, canSelectWhileEditing(id) {
        // Shown and hidden by UIKit with the collection view's editing state.
        accessories.append(.multiselect(displayed: .whenEditing))
      }
      if isLevel, node.children != nil {
        // A container opens its level; the indicator says so, like a navigation link. While
        // editing, a tap selects the container instead.
        accessories.append(.disclosureIndicator(displayed: .whenNotEditing))
      }
      cell.accessories = accessories
    }

    /// Expands or collapses an item on the user's behalf.
    private func toggle(_ id: ID) {
      if let level = renderer?.level {
        if tree.isExpandable(id) { level.open(id) }
        return
      }
      guard !tree.children(of: id).isEmpty else { return }
      userChangedExpansion(of: id, expanded: !displayedExpansion.contains(id))
    }

    /// Whether rows start drags from their hosted content: only with a SwiftUI context menu.
    private var rowsDragThemselves: Bool {
      guard let behavior = renderer?.behavior else { return false }
      return behavior.contextMenuItems == nil && behavior.contextMenu != nil
    }

    // MARK: Expansion

    /// The expansion shown: the binding plus elements spring-loaded open during the current drag.
    var displayedExpansion: Set<ID> {
      // A level never shows children below its rows.
      if renderer?.level != nil { return [] }
      return (renderer?.expansion ?? []).union(springLoaded)
    }

    private func userChangedExpansion(of id: ID, expanded: Bool) {
      guard !isApplyingUpdate, let renderer else { return }
      appliedExpansion = nil
      hierarchyReveal.cancel()
      if expanded, !renderer.expansion.contains(id) {
        renderer.expansion.insert(id)
      } else if !expanded, renderer.expansion.contains(id) {
        renderer.expansion.remove(id)
      }
    }

    // MARK: Selection

    private func selectedIDs(in selection: OutlineSelection<ID>) -> Set<ID> {
      switch selection {
      case .none: []
      case .single(let binding): binding.wrappedValue.map { [$0] } ?? []
      case .multiple(let binding): binding.wrappedValue
      }
    }

    private func applySelection(_ ids: Set<ID>) {
      guard let collectionView, let dataSource else { return }
      let desired = Set(ids.compactMap { dataSource.indexPath(for: $0) })
      let current = Set(collectionView.indexPathsForSelectedItems ?? [])
      for indexPath in current.subtracting(desired) {
        collectionView.deselectItem(at: indexPath, animated: false)
      }
      for indexPath in desired.subtracting(current) {
        collectionView.selectItem(at: indexPath, animated: false, scrollPosition: [])
      }
    }

    /// The identifiers of the currently selected items.
    var selectedItemIDs: [ID] {
      (collectionView?.indexPathsForSelectedItems ?? []).compactMap {
        dataSource?.itemIdentifier(for: $0)
      }
    }

    private func writeSelection() {
      guard !isApplyingUpdate, let renderer else { return }
      let ids = selectedItemIDs
      if let editing = renderer.behavior.activeEditing {
        // Only rows on screen can be selected for editing, so they make up the whole selection.
        let selected = Set(ids)
        if editing.selection.wrappedValue != selected { editing.selection.wrappedValue = selected }
        return
      }
      reveal.userSelected(Set(ids))
      switch renderer.selection {
      case .none:
        break
      case .single(let binding):
        if binding.wrappedValue != ids.first { binding.wrappedValue = ids.first }
      case .multiple(let binding):
        var selected = Set(ids)
        if let level = renderer.level {
          // This level shows only its own elements; the selection elsewhere stays.
          let shown = Set(tree.children(of: level.container))
          selected.formUnion(binding.wrappedValue.subtracting(shown))
        }
        if binding.wrappedValue != selected { binding.wrappedValue = selected }
      }
    }

    // MARK: Keyboard focus

    private func takeFocusBack() {
      deferred.schedule(.focusReturn) { [weak self] in
        // This is an explicit commit with Return, so take the focus even if SwiftUI has not yet
        // removed the text field. Ordinary row selection must leave an active text field alone.
        guard let self, let id = self.keyboardItemID,
          let indexPath = self.dataSource?.indexPath(for: id)
        else { return }
        self.updateNativeFocus(at: indexPath, takingKeyboardFocus: true, afterRenaming: true)
      }
    }

    private func canSelect(_ id: ID) -> Bool {
      guard let renderer else { return false }
      if renderer.behavior.activeEditing != nil { return canSelectWhileEditing(id) }
      if case .none = renderer.selection { return false }
      // In a level, a tap on a container opens it instead of selecting it.
      if renderer.level != nil {
        guard !tree.isExpandable(id), let element = tree.element(id) else { return false }
        return renderer.behavior.canSelect(element)
      }
      return renderer.behavior.canSelect(id, in: tree)
    }

    /// Whether the user can pick `id` while editing; section headers of the tree never.
    private func canSelectWhileEditing(_ id: ID) -> Bool {
      guard let renderer, let editing = renderer.behavior.editing, let element = tree.element(id)
      else { return false }
      if renderer.level == nil, renderer.behavior.sectionTitle(of: id, in: tree) != nil {
        return false
      }
      return editing.canSelect?(element) ?? true
    }

    /// The selection a drag of a selected row takes along: the rows picked while editing, or a
    /// multiple selection.
    private func multipleSelection(of renderer: Renderer) -> Set<ID>? {
      if let editing = renderer.behavior.activeEditing { return editing.selection.wrappedValue }
      if case .multiple(let binding) = renderer.selection { return binding.wrappedValue }
      return nil
    }

    /// Removes rows from the editing selection that the tree no longer shows: gone, or hidden in
    /// a collapsed container. Levels leave this to the drill-down stack, which knows the level on
    /// top; the levels below it stay in place.
    private func pruneEditingSelection() {
      guard renderer?.level == nil, let editing = renderer?.behavior.activeEditing else { return }
      let current = editing.selection.wrappedValue
      guard !current.isEmpty else { return }
      let shown = Set(displayedRows.map(\.id))
      let kept = current.filter(shown.contains)
      guard kept.count != current.count else { return }
      // Not during SwiftUI's update of the view.
      deferred.schedule(.editingPrune) {
        if editing.selection.wrappedValue == current { editing.selection.wrappedValue = kept }
      }
    }

    /// Keyboard movement and UIKit focus must agree on which rows can be entered.
    private func canFocus(_ id: ID) -> Bool {
      if renderer?.level != nil { return canSelect(id) || tree.isExpandable(id) }
      return canSelect(id) || !tree.children(of: id).isEmpty
    }

    private var keyboardItemID: ID? {
      if let focusedItemID, tree.contains(focusedItemID), displayedRowsContain(focusedItemID) {
        return focusedItemID
      }
      return selectedItemIDs.first { displayedRowsContain($0) }
    }

    func canHandleKeyboardAction(_ action: OutlineKeyboardAction) -> Bool {
      if action == .delete {
        return renderer?.behavior.deleteAction != nil && !deletableIDs.isEmpty
      }
      if action == .previous || action == .next {
        return displayedRows.contains {
          canFocus($0.id)
        }
      }
      guard let id = keyboardItemID else { return false }
      switch action {
      case .indent, .outdent:
        guard let renderer, renderer.behavior.hierarchyKeyboardShortcuts,
          selectedIDs(in: renderer.selection).count <= 1
        else { return false }
        return canMoveHierarchy(id, direction: action == .indent ? .indent : .outdent)
      case .moveUp, .moveDown:
        guard let renderer, selectedIDs(in: renderer.selection).count <= 1 else { return false }
        return canReorder(id, direction: action == .moveUp ? .up : .down)
      case .previous, .next:
        return true
      case .expand:
        if renderer?.level != nil { return tree.isExpandable(id) }
        return !tree.children(of: id).isEmpty
      case .collapse:
        if let level = renderer?.level { return level.close != nil }
        return !tree.children(of: id).isEmpty || tree.parent(of: id) != nil
      case .toggle:
        if renderer?.level != nil, tree.isExpandable(id) { return true }
        return !tree.children(of: id).isEmpty || renderer?.behavior.primaryAction != nil
      case .activate:
        if renderer?.level != nil, tree.isExpandable(id) { return true }
        return renderer?.behavior.primaryAction != nil
          || (!canSelect(id) && !tree.children(of: id).isEmpty)
      case .delete:
        return false
      }
    }

    /// The rows Delete applies to: those picked while editing, otherwise the selected rows,
    /// limited to the rows this outline or level shows.
    private var deletableIDs: Set<ID> {
      guard let renderer else { return [] }
      let shown = Set(displayedRows.map(\.id))
      if let editing = renderer.behavior.activeEditing {
        return editing.selection.wrappedValue.intersection(shown)
      }
      return selectedIDs(in: renderer.selection).intersection(shown)
    }

    /// Horizontal arrows navigate the hierarchy; Return activates and Space toggles containers.
    func handleKeyboardAction(_ action: OutlineKeyboardAction) {
      guard canHandleKeyboardAction(action) else { return }
      if action != .indent && action != .outdent { hierarchyReveal.cancel() }
      if action == .delete {
        renderer?.behavior.deleteAction?(deletableIDs)
        return
      }
      if keyboardItemID == nil, action == .previous || action == .next {
        let candidates = displayedRows.filter {
          canFocus($0.id)
        }
        if let row = action == .next ? candidates.first : candidates.last { focus(row.id) }
        return
      }
      guard let id = keyboardItemID else { return }
      // In a level, the forward arrow, Space and Return open a container, and the backward arrow
      // returns to the level above.
      if let level = renderer?.level {
        switch action {
        case .expand, .toggle, .activate:
          if tree.isExpandable(id) {
            level.open(id)
            return
          }
        case .collapse:
          level.close?()
          return
        default:
          break
        }
      }
      let children = tree.children(of: id)
      switch action {
      case .indent, .outdent:
        _ = moveHierarchy(id, direction: action == .indent ? .indent : .outdent)
      case .moveUp, .moveDown:
        _ = reorder(id, direction: action == .moveUp ? .up : .down)
      case .previous, .next:
        let rows = displayedRows
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        let step = action == .next ? 1 : -1
        var next = index + step
        while rows.indices.contains(next) {
          let candidate = rows[next].id
          if canFocus(candidate) {
            focus(candidate)
            return
          }
          next += step
        }
      case .expand:
        if displayedExpansion.contains(id) {
          if let child = children.first(where: canFocus) { focus(child) }
        } else {
          userChangedExpansion(of: id, expanded: true)
        }
      case .collapse:
        if displayedExpansion.contains(id), !children.isEmpty {
          userChangedExpansion(of: id, expanded: false)
        } else if let parent = tree.parent(of: id) {
          focus(parent)
        }
      case .toggle:
        if !children.isEmpty { toggle(id) } else { activate(id) }
      case .activate:
        if !canSelect(id), !children.isEmpty { toggle(id) } else { activate(id) }
      case .delete:
        break
      }
    }

    private func activate(_ id: ID) {
      guard renderer?.behavior.activeEditing == nil else { return }
      renderer?.behavior.primaryAction?(activatedIDs(for: id))
    }

    func canReorder(_ id: ID, direction: OutlineReorderDirection) -> Bool {
      guard let renderer else { return false }
      return renderer.behavior.reorderingProposal(
        for: id, direction: direction, tree: tree, expanded: displayedExpansion) != nil
    }

    @discardableResult func reorder(_ id: ID, direction: OutlineReorderDirection) -> Bool {
      guard let renderer else { return false }
      return renderer.behavior.reorder(
        id, direction: direction, tree: tree, expanded: displayedExpansion)
    }

    func canMoveHierarchy(_ id: ID, direction: OutlineHierarchyDirection) -> Bool {
      guard let renderer else { return false }
      return renderer.behavior.hierarchyProposal(
        for: id, direction: direction, tree: tree, expanded: displayedExpansion,
        readsLiveData: false) != nil
    }

    @discardableResult func moveHierarchy(_ id: ID, direction: OutlineHierarchyDirection) -> Bool {
      guard let renderer, let collectionView, let drop = renderer.behavior.drop,
        let proposal = renderer.behavior.hierarchyProposal(
          for: id, direction: direction, tree: tree, expanded: displayedExpansion)
      else { return false }
      let selected = selectedIDs(in: renderer.selection)
      let focused = collectionView.isFirstResponder
      guard drop.perform(proposal, .move) else { return false }
      hierarchyReveal.record(proposal, selection: selected, focused: focused)
      return true
    }

    private func focus(_ id: ID) {
      hierarchyReveal.cancel()
      guard canFocus(id), let collectionView, let indexPath = dataSource?.indexPath(for: id)
      else { return }
      focusedItemID = id
      if canSelect(id) {
        applySelection([id])
        writeSelection()
      }
      collectionView.scrollToItem(at: indexPath, at: .centeredVertically, animated: false)
      updateNativeFocus(at: indexPath)
    }

    private func updateNativeFocus(
      at indexPath: IndexPath, takingKeyboardFocus: Bool = false, afterRenaming: Bool = false
    ) {
      guard let collectionView = collectionView as? SnagCollectionView else { return }
      collectionView.layoutIfNeeded()
      // Set the preferred cell before becoming first responder, otherwise UIKit can focus its
      // remembered row and overwrite the row the user just touched or renamed.
      collectionView.keyboardFocusTarget = collectionView.cellForItem(at: indexPath)
      defer { collectionView.keyboardFocusTarget = nil }
      if takingKeyboardFocus {
        if afterRenaming {
          collectionView.becomeFirstResponder()
        } else if !collectionView.takeKeyboardFocus() {
          return
        }
      }
      let focusSystem = UIFocusSystem(for: collectionView)
      focusSystem?.requestFocusUpdate(to: collectionView)
      focusSystem?.updateFocusIfNeeded()
    }

    func collectionView(
      _ collectionView: UICollectionView, canFocusItemAt indexPath: IndexPath
    ) -> Bool {
      guard let id = dataSource?.itemIdentifier(for: indexPath) else { return false }
      return canFocus(id)
    }

    func collectionView(
      _ collectionView: UICollectionView, selectionFollowsFocusForItemAt indexPath: IndexPath
    ) -> Bool {
      // While editing, moving the focus must not change which rows are picked.
      guard renderer?.behavior.activeEditing == nil,
        let id = dataSource?.itemIdentifier(for: indexPath)
      else { return false }
      return canSelect(id)
    }

    func collectionView(
      _ collectionView: UICollectionView,
      didUpdateFocusIn context: UICollectionViewFocusUpdateContext,
      with coordinator: UIFocusAnimationCoordinator
    ) {
      // Hosted content can briefly own native focus without an index path. Retain the logical
      // outline position, including headers which deliberately have no selected index path.
      if let id = context.nextFocusedIndexPath.flatMap({ dataSource?.itemIdentifier(for: $0) }) {
        focusedItemID = id
      }
    }

    // MARK: Dragging

    /// How a row shows that a drop would land on or next to it.
    enum DropIndicator: Equatable {
      /// The drop lands onto the row.
      case onto(ID)
      /// The drop is inserted at the top or bottom edge of the row, at the given nesting depth.
      case line(ID, atBottom: Bool, depth: Int)

      /// The row that draws the indicator.
      var id: ID {
        switch self {
        case .onto(let id), .line(let id, _, _): id
        }
      }
    }

    /// The private type that marks rows dragged from this outline; see `OutlineDragContext`.
    private var draggedRowType: String { dragContext.rowType }

    /// The elements of the drag that is in progress, recorded when it is prepared.
    var currentDragIDs: [ID] { dragTracker.ids }
    /// The drag from this outline, shared with the other levels of a drill-down stack.
    var dragTracker: OutlineDragTracker<ID> { dragContext.tracker }

    /// This outline's own drag context, unless the levels of a drill-down stack share one.
    private let ownDragContext = OutlineDragContext<ID>()
    private var dragContext: OutlineDragContext<ID> { renderer?.dragContext ?? ownDragContext }

    /// The frames of the visible rows when the drag entered the list, in display order.
    ///
    /// While the user drags, UIKit moves cells aside to preview an insertion — the dragged row's
    /// placeholder then sits under the finger. Hit-testing that moving layout would keep finding
    /// the dragged row itself, so drops are located against the frames from before the preview.
    private var dragRowFrames: [CGRect]?
    /// The rows shown while the pointer hovers over the list, kept until the rows change, so a
    /// hover does not compute the visible part of the tree at every position.
    private var dragRows: [VisibleRow<ID>]?

    /// Where the current drop would land, drawn by the rows themselves.
    ///
    /// UIKit's own feedback moves cells aside to open a gap, so the row under the finger slides
    /// away and the target flips back and forth. The rows stay in place instead, and draw either a
    /// highlight (onto the row) or an insertion line at one edge, indented to the target level.
    private var dropIndicator: DropIndicator? {
      didSet {
        // Only the rows that showed or now show the indicator draw it differently.
        if dropIndicator != oldValue {
          refreshVisibleCells(showing: Set([oldValue?.id, dropIndicator?.id].compactMap { $0 }))
        }
      }
    }

    /// The host's answers for the current drag and snapshot.
    private var dropCache = DropResolutionCache<ID>()
    /// Where the elements would land if the user lifted the finger now, before the host's answer.
    private var pendingTarget: OutlineDropTarget<ID>?

    /// Starts a drag from the row of `id`, called by the row's hosted content.
    ///
    /// Rows drag through SwiftUI, from the same view as their context menu, so a long press shows
    /// the menu and moving the finger lifts the row out of it — like the Files app. A row that
    /// belongs to a multiple selection drags the whole selection.
    func beginDrag(from id: ID) -> NSItemProvider {
      // Not a start yet: SwiftUI asks for the provider also when a long press only shows the menu.
      dragTracker.prepare(dragIDs(from: id))
      return dragItemProvider()
    }

    /// The elements a drag from the row of `id` carries: the row, or the draggable rows of the
    /// multiple selection it belongs to, in display order.
    private func dragIDs(from id: ID) -> [ID] {
      guard let renderer, let element = tree.element(id), renderer.behavior.isDraggable(element)
      else { return [] }
      guard let group = multipleSelection(of: renderer), group.contains(id) else { return [id] }
      return displayedRows.map(\.id).filter { row in
        group.contains(row) && tree.element(row).map(renderer.behavior.isDraggable) == true
      }
    }

    /// The host's summary of a drag from the row of `id`, for rows that drag through SwiftUI.
    ///
    /// Built with the row, which is shown anew whenever the selection changes, so it shows what
    /// a drag from the row would carry.
    func dragSummary(from id: ID) -> AnyView? {
      let ids = dragIDs(from: id)
      guard !ids.isEmpty else { return nil }
      return renderer?.behavior.dragPreview?(ids)
    }

    /// A drag preview with the host's summary of the current drag; `nil` without one, which keeps
    /// UIKit's image of the row.
    func dragSummaryPreview() -> (() -> UIDragPreview?)? {
      let ids = currentDragIDs
      guard !ids.isEmpty, let collectionView, let preview = renderer?.behavior.dragPreview?(ids)
      else { return nil }
      let traitCollection = collectionView.traitCollection
      let traits = OutlineDragPreviewImage.Traits(
        scale: traitCollection.displayScale,
        colorScheme: traitCollection.userInterfaceStyle == .dark ? .dark : .light,
        locale: locale, layoutDirection: layoutDirection,
        dynamicTypeSize: dynamicTypeSizeOverride
          ?? DynamicTypeSize(traitCollection.preferredContentSizeCategory))
      return {
        guard let image = OutlineDragPreviewImage.render(preview, traits: traits) else {
          return nil
        }
        let view = UIImageView(
          image: UIImage(cgImage: image, scale: traits.scale, orientation: .up))
        return UIDragPreview(view: view, parameters: Self.transparentPreviewParameters())
      }
    }

    /// Shows a preview as drawn, without a background or a shadow of its bounds.
    private static func transparentPreviewParameters() -> UIDragPreviewParameters {
      let parameters = UIDragPreviewParameters()
      parameters.backgroundColor = .clear
      parameters.shadowPath = UIBezierPath()
      return parameters
    }

    /// A preview that shows nothing, for rows added to a drag the summary already counts.
    private static func emptyDragPreview() -> UIDragPreview {
      UIDragPreview(
        view: UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1)),
        parameters: transparentPreviewParameters())
    }

    /// An item provider marked with this outline's private type.
    private func dragItemProvider() -> NSItemProvider {
      // iOS offers a drag to drop targets only if it carries at least one type.
      let provider = NSItemProvider()
      provider.registerDataRepresentation(
        forTypeIdentifier: draggedRowType, visibility: .ownProcess
      ) { completion in
        completion(Data(), nil)
        return nil
      }
      return provider
    }

    func collectionView(
      _ collectionView: UICollectionView, itemsForBeginning session: UIDragSession,
      at indexPath: IndexPath
    ) -> [UIDragItem] {
      guard let id = draggableID(at: indexPath) else { return [] }
      let item = UIDragItem(itemProvider: beginDrag(from: id))
      // The lift shows the row; once the finger moves, the drag turns into the summary.
      if let summary = dragSummaryPreview() { item.previewProvider = summary }
      return [item]
    }

    func collectionView(
      _ collectionView: UICollectionView, itemsForAddingTo session: UIDragSession,
      at indexPath: IndexPath, point: CGPoint
    ) -> [UIDragItem] {
      guard let id = draggableID(at: indexPath), !currentDragIDs.contains(id) else { return [] }
      dragTracker.add([id])
      let item = UIDragItem(itemProvider: dragItemProvider())
      // The summary on the first item counts the added row; the row adds no image of its own.
      if let summary = dragSummaryPreview() {
        item.previewProvider = { Self.emptyDragPreview() }
        session.items.first?.previewProvider = summary
      }
      return [item]
    }

    func collectionView(
      _ collectionView: UICollectionView, dragSessionWillBegin session: UIDragSession
    ) {
      dragTracker.begin()
    }

    func collectionView(
      _ collectionView: UICollectionView, dragSessionDidEnd session: UIDragSession
    ) {
      endHover()
      dragTracker.end()
    }

    private func draggableID(at indexPath: IndexPath) -> ID? {
      guard let behavior = renderer?.behavior,
        let id = dataSource?.itemIdentifier(for: indexPath),
        let element = tree.element(id), behavior.isDraggable(element)
      else { return nil }
      return id
    }

    /// The elements of this outline being dragged in `session`, in order.
    private func draggedIDs(in session: UIDropSession) -> [ID] {
      isOwn(session) ? currentDragIDs : []
    }

    /// Whether `session` drops rows dragged from this outline, rather than content from elsewhere.
    private func isOwn(_ session: UIDropSession) -> Bool {
      session.localDragSession != nil
        && session.hasItemsConforming(toTypeIdentifiers: [draggedRowType])
    }

    /// Where a drop lands: *onto* a row while the finger rests on its middle half, otherwise
    /// *between* rows, resolved with the gap rule of `dropTarget(forGap:in:)`. The empty space
    /// below the last row inserts at the end of the root level, like a drop there on macOS.
    ///
    /// - Parameters:
    ///   - row: The visible row under the finger, if any.
    ///   - verticalFraction: Where the finger is within that row, from `0` (top) to `1` (bottom).
    ///   - rows: The visible rows.
    func dropTarget(
      over row: Int?, verticalFraction: CGFloat, in rows: [VisibleRow<ID>]
    ) -> OutlineDropTarget<ID> {
      let container = renderer?.level?.container
      guard let row, rows.indices.contains(row) else {
        return .insert(into: container, at: tree.children(of: container).count)
      }
      if (0.25...0.75).contains(verticalFraction) {
        return .onto(rows[row].id)
      }
      let gap = verticalFraction < 0.25 ? row : row + 1
      // Above the first row of a level: at the start of its container.
      if renderer?.level != nil, gap == 0 { return .insert(into: container, at: 0) }
      return tree.dropTarget(forGap: gap, in: rows)
    }

    func collectionView(
      _ collectionView: UICollectionView, canHandle session: UIDropSession
    ) -> Bool {
      !draggedIDs(in: session).isEmpty
    }

    func collectionView(
      _ collectionView: UICollectionView, dropSessionDidUpdate session: UIDropSession,
      withDestinationIndexPath destinationIndexPath: IndexPath?
    ) -> UICollectionViewDropProposal {
      let interval = outlineSignposter.beginInterval(
        "Drop hover", id: outlineSignposter.makeSignpostID())
      defer { outlineSignposter.endInterval("Drop hover", interval) }
      pendingTarget = nil
      guard renderer?.behavior.drop != nil else {
        dragTracker.recordProposal(allowed: false, at: ObjectIdentifier(self))
        return UICollectionViewDropProposal(operation: .forbidden)
      }
      let location = session.location(in: collectionView)
      let rows = dragRows ?? displayedRows
      dragRows = rows
      let frames = dragRowFrames ?? captureRowFrames(count: rows.count)
      let hit = Self.row(at: location.y, in: frames)
      let target = dropTarget(over: hit.row, verticalFraction: hit.fraction, in: rows)
      updateSpringLoading(for: target)

      guard let resolved = proposeDrop(of: draggedIDs(in: session), at: target) else {
        dropIndicator = nil
        return UICollectionViewDropProposal(operation: .forbidden)
      }
      pendingTarget = target
      dropIndicator = indicator(for: resolved.proposal.target, near: hit, in: rows)

      let operation: UIDropOperation = resolved.operation == .copy ? .copy : .move
      // `.unspecified` keeps UIKit from moving cells aside; the rows draw the feedback.
      return UICollectionViewDropProposal(operation: operation, intent: .unspecified)
    }

    func collectionView(
      _ collectionView: UICollectionView,
      performDropWith coordinator: UICollectionViewDropCoordinator
    ) {
      dropIndicator = nil
      guard let target = pendingTarget else { return }
      pendingTarget = nil
      // The host changes its data; the next update animates the rows to their new place.
      _ = performDrop(of: currentDragIDs, at: target)
    }

    /// Asks the host whether and where `ids` may be dropped at `target`, reusing its answer until
    /// the data changes.
    func resolveDrop(
      of ids: [ID], at target: OutlineDropTarget<ID>
    ) -> (proposal: OutlineDropProposal<ID>, operation: OutlineDropOperation)? {
      guard let renderer, let drop = renderer.behavior.drop, !ids.isEmpty else { return nil }
      // The host's current pins, read once per drag: rows out of view do not track theirs.
      let isPinned = renderer.behavior.liveIsPinned ?? renderer.behavior.isPinned
      let sources = dropCache.sources(for: ids) {
        drop.dragSources(ids, tree: tree, isPinned: isPinned)
      }
      let lastPinnedIndex = dropCache.pinnedSpans.lastPinnedIndex(in: tree, isPinned: isPinned)
      let expanded = displayedExpansion
      let tree = tree
      // Plain values and no nested closures here: the Swift 6.2 compiler crashes in its
      // sendability analysis on the nested form.
      return dropCache.resolution(for: ids, target: target) {
        let signpost = outlineSignposter.beginInterval(
          "Drop resolution", id: outlineSignposter.makeSignpostID(), "\(ids.count) dragged")
        defer { outlineSignposter.endInterval("Drop resolution", signpost) }
        return drop.resolve(
          sources: sources, target: target, tree: tree, expanded: expanded,
          isPinned: isPinned, lastPinnedIndex: lastPinnedIndex)
      }
    }

    /// Resolves the drop of `ids` at the position under the finger and records for the session
    /// whether the drop is allowed there.
    func proposeDrop(
      of ids: [ID], at target: OutlineDropTarget<ID>
    ) -> (proposal: OutlineDropProposal<ID>, operation: OutlineDropOperation)? {
      let resolved = resolveDrop(of: ids, at: target)
      dragTracker.recordProposal(allowed: resolved != nil, at: ObjectIdentifier(self))
      return resolved
    }

    /// Lets the host perform a drop and returns whether it did.
    ///
    /// The drop is resolved again, because the host's data may have changed since the finger last
    /// moved; a proposal from before that change could carry outdated positions.
    func performDrop(of ids: [ID], at target: OutlineDropTarget<ID>) -> Bool {
      guard let drop = renderer?.behavior.drop, let resolved = resolveDrop(of: ids, at: target)
      else {
        dragTracker.recordDrop(performed: false, operation: .move)
        return false
      }
      let performed = drop.perform(resolved.proposal, resolved.operation)
      dragTracker.recordDrop(performed: performed, operation: resolved.operation)
      return performed
    }

    func collectionView(
      _ collectionView: UICollectionView, dropSessionDidEnter session: UIDropSession
    ) {
      dragRowFrames = nil
      dragRows = nil
      // Rows that drag through SwiftUI report no drag session; their drag begins where it first
      // enters a list.
      if isOwn(session) { dragTracker.begin() }
    }

    func collectionView(
      _ collectionView: UICollectionView, dropSessionDidExit session: UIDropSession
    ) {
      endHover()
      dragTracker.recordExit(from: ObjectIdentifier(self))
    }

    func collectionView(
      _ collectionView: UICollectionView, dropSessionDidEnd session: UIDropSession
    ) {
      endHover()
      // Every level the drag entered reports the end; the session ends with the first.
      if isOwn(session) { dragTracker.end() }
    }

    /// Clears what hovering over this list created: the pending target, the recorded row frames,
    /// the drop feedback, the host's cached answers and spring-loaded elements.
    private func endHover() {
      pendingTarget = nil
      dragRowFrames = nil
      dragRows = nil
      dropIndicator = nil
      dropCache.removeAll()
      endSpringLoading()
    }

    // MARK: Spring-loading

    /// Opens collapsed elements the finger rests on during a drag.
    private lazy var springLoader = OutlineSpringLoader<ID>(
      hooks: .init(
        toClose: { [unowned self] opened, parent in
          self.tree.springLoadedToClose(opened, targetParent: parent)
        },
        canOpen: { [unowned self] id in !self.tree.children(of: id).isEmpty },
        delay: { [unowned self] in self.springLoadingDelay },
        candidate: { [unowned self] target in self.springLoadCandidate(for: target) },
        openElsewhere: { [unowned self] id in
          guard let level = self.renderer?.level else { return false }
          // The drag continues in the pushed level, which shares this drag's context.
          level.open(id)
          return true
        },
        show: { [unowned self] _, _ in self.applySpringLoadedExpansion() }
      ))
    /// Collapsed elements opened temporarily by resting on them during the current drag.
    var springLoaded: [ID] { springLoader.opened }
    /// Finishes once the pending spring-loading has opened its element or was cancelled, for tests.
    func springLoadingSettled() async {
      await springLoader.settled()
    }
    /// Replaces the spring-loading delay, for tests.
    var springLoadingDelayOverride: Duration?

    private var springLoadingDelay: Duration? {
      guard let renderer, renderer.springLoading != .disabled else { return nil }
      return springLoadingDelayOverride ?? .milliseconds(600)
    }

    private func synchronizeSpringLoading() {
      springLoader.resync()
    }

    /// Opens collapsed elements the finger rests on and closes the ones it has left.
    func updateSpringLoading(for target: OutlineDropTarget<ID>) {
      springLoader.hover(target)
    }

    /// The collapsed element that dropping onto `target` would open; in a level, only the
    /// containers it lists, which open as a level of their own.
    private func springLoadCandidate(for target: OutlineDropTarget<ID>) -> ID? {
      guard target.childIndex == nil, let id = target.parent, !tree.children(of: id).isEmpty,
        !displayedExpansion.contains(id)
      else { return nil }
      if let level = renderer?.level, tree.parent(of: id) != level.container { return nil }
      return id
    }

    /// Closes what spring-loading opened, unless the host expanded it in the meantime — for
    /// example to reveal the elements just dropped into it.
    func endSpringLoading() {
      springLoader.end()
    }

    /// Shows the current expansion; the row frames recorded for the drag are captured anew.
    private func applySpringLoadedExpansion() {
      dropCache.removeAll()
      applySnapshot(animatingDifferences: true)
      dragRowFrames = nil
      dragRows = nil
      refreshVisibleCells()
    }

    /// The feedback for a resolved drop target, next to the row under the finger.
    ///
    /// Insertions are drawn as a line at the edge of a row adjacent to the insertion point: below
    /// the row above it, or above the first row when inserting at the very top.
    func indicator(
      for target: OutlineDropTarget<ID>, near hit: (row: Int?, fraction: CGFloat),
      in rows: [VisibleRow<ID>]
    ) -> DropIndicator? {
      guard let childIndex = target.childIndex else {
        return target.parent.map(DropIndicator.onto)
      }
      let depth = target.parent.map(childIndentationDepth) ?? 0
      let siblings = tree.children(of: target.parent)
      if childIndex > 0, siblings.indices.contains(childIndex - 1) {
        // Below the previous sibling — or below the last visible row of its expanded subtree.
        let previous = siblings[childIndex - 1]
        let lastVisible = rows.last { row in
          row.id == previous || tree.isDescendant(row.id, of: previous)
        }
        return lastVisible.map { .line($0.id, atBottom: true, depth: depth) }
      }
      if let first = siblings.first {
        return .line(first, atBottom: false, depth: depth)
      }
      // Inserting into an empty, expanded parent: below the parent row itself.
      return target.parent.map { .line($0, atBottom: true, depth: depth) }
    }

    /// The indentation of the children of `parent`: one level deeper, except below a section
    /// header, whose entries are not indented.
    private func childIndentationDepth(of parent: ID) -> Int {
      guard let behavior = renderer?.behavior, renderer?.level == nil else { return 0 }
      if behavior.sectionTitle(of: parent, in: tree) != nil { return 0 }
      return behavior.indentationDepth(of: parent, in: tree) + 1
    }

    /// Records the frames of the first `count` rows before UIKit starts previewing insertions.
    private func captureRowFrames(count: Int) -> [CGRect] {
      guard let collectionView else { return [] }
      let interval = outlineSignposter.beginInterval(
        "Row frames", id: outlineSignposter.makeSignpostID(), "\(count) rows")
      defer { outlineSignposter.endInterval("Row frames", interval) }
      let frames = (0..<count).map { item in
        collectionView.layoutAttributesForItem(at: IndexPath(item: item, section: 0))?.frame
          ?? .zero
      }
      dragRowFrames = frames
      return frames
    }

    /// The row whose frame contains `y`, and where within it `y` lies, from `0` to `1`.
    ///
    /// Above the first row the result is the first row's top edge; below the last row there is no
    /// row, which appends at the end.
    static func row(at y: CGFloat, in frames: [CGRect]) -> (row: Int?, fraction: CGFloat) {
      if let first = frames.first, y < first.minY { return (0, 0) }
      for (index, frame) in frames.enumerated() where frame.height > 0 && frame.maxY > y {
        return (index, (y - frame.minY) / frame.height)
      }
      return (nil, 0.5)
    }

    /// The elements an action on `id` applies to: the selection if `id` is part of it, otherwise
    /// `id` alone. Selected elements that the data no longer contains are left out.
    func activatedIDs(for id: ID) -> Set<ID> {
      guard let renderer else { return [id] }
      let selected =
        renderer.behavior.activeEditing?.selection.wrappedValue
        ?? selectedIDs(in: renderer.selection)
      return selected.contains(id) ? selected.filter(tree.contains) : [id]
    }

    // MARK: Native context menu

    func collectionView(
      _ collectionView: UICollectionView,
      contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint
    ) -> UIContextMenuConfiguration? {
      guard let renderer, let menuItems = renderer.behavior.contextMenuItems else { return nil }
      let ids: Set<ID>
      if let first = indexPaths.first, let id = dataSource?.itemIdentifier(for: first) {
        ids = activatedIDs(for: id)
      } else {
        // Empty space: only outlines with selection offer a menu there, as on macOS.
        if case .none = renderer.selection { return nil }
        ids = []
      }
      let items = menuItems(ids)
      guard !items.isEmpty else { return nil }
      return UIContextMenuConfiguration(actionProvider: { _ in
        UIMenu(children: Self.menuElements(for: items))
      })
    }

    // MARK: Swipe actions

    /// The host's swipe actions for a row at one edge, or `nil` for no swipe.
    func swipeActionsConfiguration(
      at indexPath: IndexPath, edge: HorizontalEdge
    ) -> UISwipeActionsConfiguration? {
      let swipe =
        switch edge {
        case .leading: renderer?.behavior.leadingSwipeActions
        case .trailing: renderer?.behavior.trailingSwipeActions
        }
      guard let swipe, renderer?.behavior.activeEditing == nil,
        let id = dataSource?.itemIdentifier(for: indexPath)
      else { return nil }
      let actions = swipe.actions(id).compactMap(Self.contextualAction(for:))
      guard !actions.isEmpty else { return nil }
      let configuration = UISwipeActionsConfiguration(actions: actions)
      configuration.performsFirstActionWithFullSwipe = swipe.allowsFullSwipe
      return configuration
    }

    /// A swipe action for a menu action; `nil` for submenus, dividers and disabled actions,
    /// which swiping has no place for.
    static func contextualAction(for item: OutlineMenuItem) -> UIContextualAction? {
      guard case .action(let perform) = item.kind, !item.isDisabled else { return nil }
      let action = UIContextualAction(
        style: item.isDestructive ? .destructive : .normal, title: item.title
      ) { _, _, completion in
        MainActor.assumeIsolated { perform() }
        completion(true)
      }
      action.image = item.systemImage.flatMap { UIImage(systemName: $0) }
      return action
    }

    /// Converts menu items to UIKit menu elements; dividers start inline sections.
    static func menuElements(for items: [OutlineMenuItem]) -> [UIMenuElement] {
      var sections: [[UIMenuElement]] = [[]]
      for item in items {
        let image = item.systemImage.flatMap { UIImage(systemName: $0) }
        switch item.kind {
        case .divider:
          sections.append([])
        case .menu(let children):
          if item.isDisabled {
            sections[sections.count - 1].append(
              UIAction(title: item.title, image: image, attributes: .disabled) { _ in })
            continue
          }
          sections[sections.count - 1].append(
            UIMenu(title: item.title, image: image, children: menuElements(for: children)))
        case .action(let perform):
          var attributes: UIMenuElement.Attributes = []
          if item.isDestructive { attributes.insert(.destructive) }
          if item.isDisabled { attributes.insert(.disabled) }
          sections[sections.count - 1].append(
            UIAction(title: item.title, image: image, attributes: attributes) { _ in
              MainActor.assumeIsolated { perform() }
            })
        }
      }
      let nonEmpty = sections.filter { !$0.isEmpty }
      guard nonEmpty.count > 1 else { return nonEmpty.first ?? [] }
      return nonEmpty.map { UIMenu(options: .displayInline, children: $0) }
    }

    // MARK: UICollectionViewDelegate

    func collectionView(
      _ collectionView: UICollectionView, performPrimaryActionForItemAt indexPath: IndexPath
    ) {
      guard let primaryAction = renderer?.behavior.primaryAction,
        renderer?.behavior.activeEditing == nil,
        let id = dataSource?.itemIdentifier(for: indexPath)
      else { return }
      primaryAction(activatedIDs(for: id))
    }

    func collectionView(
      _ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath
    ) -> Bool {
      guard let id = dataSource?.itemIdentifier(for: indexPath) else { return false }
      if renderer?.behavior.activeEditing != nil { return canSelectWhileEditing(id) }
      if let level = renderer?.level, tree.isExpandable(id) {
        // A tap on a container opens its level; the row only flashes its highlight.
        level.open(id)
        return false
      }
      return canSelect(id)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
      if !isApplyingUpdate { hierarchyReveal.cancel() }
      focusedItemID = dataSource?.itemIdentifier(for: indexPath)
      writeSelection()
      updateNativeFocus(at: indexPath, takingKeyboardFocus: true)
    }

    func collectionView(
      _ collectionView: UICollectionView, didDeselectItemAt indexPath: IndexPath
    ) {
      if !isApplyingUpdate { hierarchyReveal.cancel() }
      writeSelection()
    }
  }

  /// The line that marks where dragged rows would be inserted, like `NSOutlineView`'s indicator.
  private struct InsertionLine: View {
    let indent: CGFloat

    var body: some View {
      HStack(spacing: 0) {
        Circle().strokeBorder(.tint, lineWidth: 2).frame(width: 8, height: 8)
        Rectangle().fill(.tint).frame(height: 2)
      }
      .padding(.leading, indent)
      .allowsHitTesting(false)
    }
  }

  /// Lets a hosted row be dragged; the drag starts from the same view as the row's context menu.
  private struct RowDrag: ViewModifier {
    let begin: (() -> NSItemProvider?)?
    /// The host's summary of a drag from the row; `nil` keeps the row's own image.
    let preview: AnyView?

    func body(content: Content) -> some View {
      if let begin, let preview {
        content.wholeRowShape().onDrag {
          begin() ?? NSItemProvider()
        } preview: {
          preview
        }
      } else if let begin {
        content.wholeRowShape().onDrag { begin() ?? NSItemProvider() }
      } else {
        content
      }
    }
  }

  extension View {
    /// Spans the row and makes all of it respond, not only the shape of its content — beside a
    /// short title, too.
    fileprivate func wholeRowShape() -> some View {
      frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
    }
  }

  /// Attaches the host's context menu to a hosted row.
  private struct RowMenu: ViewModifier {
    let menu: (() -> AnyView)?

    func body(content: Content) -> some View {
      if let menu {
        content.wholeRowShape().contextMenu { menu() }
      } else {
        content
      }
    }
  }
#endif
