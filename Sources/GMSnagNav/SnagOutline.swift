import SwiftUI

/// A nested outline of the host's own data, with selection and expansion.
///
/// Pass the root elements and how to read an element's children — the same shape as SwiftUI's
/// `List(_:children:)` and `OutlineGroup`:
///
/// ```swift
/// SnagOutline(library.roots, children: \.children, selection: $selection, expansion: $expanded) {
///   item in
///   Label(item.name, systemImage: item.systemImage)
/// }
/// ```
///
/// Children are read as an optional array: `nil` marks a leaf that can never have children, while
/// an empty array marks a container that is currently empty, such as an empty folder. An empty
/// container shows no disclosure indicator, since there is nothing to reveal, but accepts drops
/// onto its row.
///
/// The outline never writes to the selection binding because the data changed. The identifier of
/// a removed element stays selected, and its row appears selected again when the element returns
/// — for example when a search filter is cleared. Remove identifiers of deleted elements from the
/// selection yourself. Collapsing a container doesn't change the selection either: its selected
/// elements stay in the binding while their rows are hidden.
///
/// When your app selects an element, the outline expands the containers above it and scrolls it
/// into view; see `outlineRevealsSelection(_:)`.
///
/// Identifiers must be unique across the whole tree, not only among siblings. A repeated
/// identifier shows only its first occurrence; see `onOutlineDuplicateIDs(_:)`. The outline keeps
/// no copy of the data between updates; every change to `data` is reflected the next time SwiftUI
/// renders the view.
///
/// ## Compact split views
///
/// A collapsed `NavigationSplitView`, such as on iPhone, navigates to its detail column by itself
/// only for selections in a SwiftUI `List`. Apply `outlineCompactNavigation(selection:column:)`
/// to the split view for the same behavior with an outline. To show one level at a time there,
/// like the Files app, add `outlineDrillDown(path:level:)`.
public struct SnagOutline<Data: RandomAccessCollection, RowContent: View>: View
where Data.Element: Identifiable, Data.Element.ID: Sendable {
  /// The type of the elements shown in the outline.
  public typealias Element = Data.Element
  /// The type identifying elements, used for selection and expansion.
  public typealias ID = Element.ID

  let data: Data
  let children: (Element) -> [Element]?
  let selection: OutlineSelection<ID>
  let expansion: Binding<Set<ID>>?
  let rowContent: (Element) -> RowContent
  var behavior = OutlineBehavior<Element>()
  var appearance = OutlineAppearance()

  @State private var internalExpansion: Set<ID> = []
  @State private var internalDrillDownPath: [ID] = []
  /// Containers the user collapsed while searching in a tree; the search expands all others.
  @State private var searchCollapsed: Set<ID> = []
  @Environment(\.springLoadingBehavior) private var springLoadingBehavior
  @Environment(\.locale) private var locale
  #if os(iOS)
    /// Whether the window is compact, so a split view around the outline collapses; `nil` until
    /// the outline has a window.
    @State private var windowIsCompact: Bool?
  #endif

  /// Creates an outline with single selection.
  ///
  /// - Parameters:
  ///   - data: The root elements.
  ///   - children: Returns the children of an element, or `nil` for a leaf. Pass a key path such
  ///     as `\.children` or a closure.
  ///   - selection: The identifier of the selected element, or `nil` if nothing is selected.
  ///   - expansion: The identifiers of the expanded elements. When omitted, the outline keeps its
  ///     expansion state internally and starts fully collapsed.
  ///   - rowContent: Builds the content of the row for an element.
  public init(
    _ data: Data,
    children: @escaping (Element) -> [Element]?,
    selection: Binding<ID?>,
    expansion: Binding<Set<ID>>? = nil,
    @ViewBuilder rowContent: @escaping (Element) -> RowContent
  ) {
    self.init(
      data, children: children, selection: .single(selection), expansion: expansion,
      rowContent: rowContent)
  }

  /// Creates an outline that allows selecting several elements at once.
  ///
  /// - Parameters:
  ///   - data: The root elements.
  ///   - children: Returns the children of an element, or `nil` for a leaf. Pass a key path such
  ///     as `\.children` or a closure.
  ///   - selection: The identifiers of the selected elements.
  ///   - expansion: The identifiers of the expanded elements. When omitted, the outline keeps its
  ///     expansion state internally and starts fully collapsed.
  ///   - rowContent: Builds the content of the row for an element.
  public init(
    _ data: Data,
    children: @escaping (Element) -> [Element]?,
    selection: Binding<Set<ID>>,
    expansion: Binding<Set<ID>>? = nil,
    @ViewBuilder rowContent: @escaping (Element) -> RowContent
  ) {
    self.init(
      data, children: children, selection: .multiple(selection), expansion: expansion,
      rowContent: rowContent)
  }

  /// Creates an outline without selection.
  ///
  /// - Parameters:
  ///   - data: The root elements.
  ///   - children: Returns the children of an element, or `nil` for a leaf. Pass a key path such
  ///     as `\.children` or a closure.
  ///   - expansion: The identifiers of the expanded elements. When omitted, the outline keeps its
  ///     expansion state internally and starts fully collapsed.
  ///   - rowContent: Builds the content of the row for an element.
  public init(
    _ data: Data,
    children: @escaping (Element) -> [Element]?,
    expansion: Binding<Set<ID>>? = nil,
    @ViewBuilder rowContent: @escaping (Element) -> RowContent
  ) {
    self.init(
      data, children: children, selection: .none, expansion: expansion, rowContent: rowContent)
  }

  private init(
    _ data: Data,
    children: @escaping (Element) -> [Element]?,
    selection: OutlineSelection<ID>,
    expansion: Binding<Set<ID>>?,
    rowContent: @escaping (Element) -> RowContent
  ) {
    self.data = data
    self.children = children
    self.selection = selection
    self.expansion = expansion
    self.rowContent = rowContent
  }

  /// The content and behavior of the view.
  public var body: some View {
    let (fullTree, behavior) = resolvedTreeAndBehavior()
    let selection = effectiveSelection
    let search = behavior.search
    let predicate = showsCompactDrillDown ? nil : search?.predicate
    let narrowed = predicate.map {
      OutlineSearchTree(data, children: children, full: fullTree, matching: $0)
    }
    let tree = narrowed?.tree ?? fullTree
    let shownBehavior = narrowed == nil ? behavior : behavior.searching()
    let shownExpansion = narrowed.map { searchExpansion($0) } ?? hostExpansion
    #if os(macOS)
      AppKitOutlineRenderer(
        tree: tree,
        selection: selection,
        expansion: shownExpansion,
        behavior: shownBehavior,
        appearance: appearance,
        springLoading: springLoadingBehavior,
        rowContent: rowContent
      )
      .modifier(EmptySpaceContextMenu(selection: selection, behavior: shownBehavior))
      .modifier(OutlineEmptyContent(isEmpty: data.isEmpty, content: behavior.emptyContent))
      .modifier(
        OutlineSearchEmpty(query: search?.query, isEmpty: narrowed?.tree.roots.isEmpty ?? false)
      )
      .safeAreaInset(edge: .top, spacing: 0) {
        if let search, search.isPresented.wrappedValue {
          OutlineSearchField(
            text: search.text, isPresented: search.isPresented,
            prompt: search.prompt ?? outlineLocalized("Search", locale: locale),
            submit: { selectFirstMatch(narrowed, behavior: behavior, tree: fullTree) }
          )
          .padding(.horizontal, 10)
          .padding(.vertical, 6)
        }
      }
      .modifier(OutlineSelectedRowsSync(selection: self.selection, rows: behavior.selectedRows))
      .modifier(searchLifecycle(search, fullTree: fullTree))
    #else
      Group {
        if let drillDown = behavior.drillDown, showsCompactDrillDown {
          OutlineDrillDownStack(
            tree: fullTree,
            selection: selection,
            expansion: hostExpansion,
            behavior: behavior,
            appearance: appearance,
            springLoading: springLoadingBehavior,
            handler: drillDown,
            path: drillDown.path ?? $internalDrillDownPath,
            rowContent: rowContent
          )
          .modifier(OutlineEmptyContent(isEmpty: data.isEmpty, content: behavior.emptyContent))
        } else {
          UIKitOutlineRenderer(
            tree: tree,
            selection: selection,
            expansion: shownExpansion,
            behavior: shownBehavior,
            appearance: appearance,
            springLoading: springLoadingBehavior,
            rowContent: rowContent
          )
          .modifier(OutlineEmptyContent(isEmpty: data.isEmpty, content: behavior.emptyContent))
          .modifier(
            OutlineSearchEmpty(
              query: search?.query, isEmpty: narrowed?.tree.roots.isEmpty ?? false)
          )
          .modifier(OutlineSearchable(search: search))
        }
      }
      .background {
        if behavior.drillDown != nil {
          WindowSizeClassReader(isCompact: $windowIsCompact)
        }
      }
      .modifier(OutlineSelectedRowsSync(selection: self.selection, rows: behavior.selectedRows))
      .modifier(searchLifecycle(search, fullTree: fullTree))
    #endif
  }

  /// Whether the outline shows one level at a time.
  private var showsCompactDrillDown: Bool {
    #if os(iOS)
      behavior.drillDown != nil && (windowIsCompact ?? WindowSizeClassReader.initialGuess)
    #else
      false
    #endif
  }

  private var hostExpansion: Binding<Set<ID>> { expansion ?? $internalExpansion }

  /// While searching in a tree: every container that leads to a match is expanded, except those
  /// the user collapsed; the host's expansion stays untouched.
  private func searchExpansion(_ narrowed: OutlineSearchTree<Element>) -> Binding<Set<ID>> {
    let containers = narrowed.included.filter { narrowed.tree.isExpandable($0) }
    return Binding(
      get: { containers.subtracting(searchCollapsed) },
      set: { searchCollapsed = containers.subtracting($0) })
  }

  private func searchLifecycle(_ search: OutlineSearch<Element>?, fullTree: OutlineTree<Element>)
    -> OutlineSearchLifecycle
  {
    OutlineSearchLifecycle(
      query: search?.query, isPresented: search?.isPresented, text: search?.text,
      newQuery: { searchCollapsed = [] },
      ended: {
        guard !showsCompactDrillDown else { return }
        // The selection made among the matches stays in view in the whole tree.
        let current = OutlineTree(data, children: children)
        var expanded = hostExpansion.wrappedValue
        for id in selectedIDs where current.contains(id) {
          expanded.formUnion(current.ancestors(of: id))
        }
        if expanded != hostExpansion.wrappedValue { hostExpansion.wrappedValue = expanded }
      })
  }

  /// The host's selected identifiers.
  private var selectedIDs: Set<ID> {
    switch effectiveSelection {
    case .none: []
    case .single(let binding): binding.wrappedValue.map { [$0] } ?? []
    case .multiple(let binding): binding.wrappedValue
    }
  }

  /// Selects the first selectable match, for Return in the search field.
  private func selectFirstMatch(
    _ narrowed: OutlineSearchTree<Element>?, behavior: OutlineBehavior<Element>,
    tree: OutlineTree<Element>
  ) {
    guard
      let id = narrowed?.firstMatch(selectable: { behavior.canSelect($0, in: tree) })
    else { return }
    switch effectiveSelection {
    case .none: break
    case .single(let binding): binding.wrappedValue = id
    case .multiple(let binding): binding.wrappedValue = [id]
    }
  }
}

extension SnagOutline {
  /// Indexes the host's tree and prepares the behavior's per-element values.
  ///
  /// The values are asked for when a row needs them, not here: each visible row reads its own
  /// in its body, where SwiftUI tracks them; see `OutlineRowValuesReader`.
  private func resolvedTreeAndBehavior() -> (OutlineTree<Element>, OutlineBehavior<Element>) {
    let interval = outlineSignposter.beginInterval("Body", id: outlineSignposter.makeSignpostID())
    let tree = OutlineTree(data, children: children)
    let behavior = behavior.resolvingHostValues()
    outlineSignposter.endInterval("Body", interval, "\(tree.count) elements")
    return (tree, behavior)
  }
}

// MARK: - Behavior modifiers

extension SnagOutline {
  /// Decides which elements can be selected.
  ///
  /// Rows of elements that are not selectable ignore clicks and taps for selection; clicking a
  /// non-selectable row that has children toggles its expansion instead. Use this for grouping elements,
  /// such as folders in a project list, that have no detail view of their own.
  ///
  /// Apply this modifier directly to the `SnagOutline`, before any other view modifier.
  ///
  /// - Parameter isSelectable: Returns whether an element can be selected. All elements are
  ///   selectable by default.
  public func outlineSelectable(_ isSelectable: @escaping (Element) -> Bool) -> Self {
    var copy = self
    copy.behavior.isSelectable = isSelectable
    return copy
  }

  /// Performs an action when the user activates elements.
  ///
  /// The action runs on a double-click, Command-O or Command-Down on macOS, and on a tap or
  /// hardware-keyboard Return on iOS. Return on macOS also activates unless it starts renaming.
  /// For outlines with selection,
  /// it receives the selected elements when the activated row is part of the selection, otherwise
  /// the activated element alone. Selected identifiers that are no longer in the data are left
  /// out.
  ///
  /// On iOS, a tap first selects the row, then runs the action.
  ///
  /// Apply this modifier directly to the `SnagOutline`, before any other view modifier.
  ///
  /// - Parameter action: Receives the identifiers of the activated elements.
  public func outlinePrimaryAction(_ action: @escaping (Set<ID>) -> Void) -> Self {
    var copy = self
    copy.behavior.primaryAction = action
    return copy
  }

  /// Adds a context menu for the elements the user right-clicks or long-presses.
  ///
  /// The menu receives the identifiers it applies to:
  ///
  /// - the whole selection when the user opens the menu on a selected row, without identifiers
  ///   that are no longer in the data,
  /// - only the clicked element when the row is not selected or not selectable,
  /// - an empty set when the menu opens on empty space in an outline with selection — useful for
  ///   actions such as "New Folder" at the root level. macOS only: on iOS, empty space shows no
  ///   menu, because a long press there would lift the whole outline.
  ///
  /// Return no content to show no menu for a set of identifiers.
  ///
  /// Apply this modifier directly to the `SnagOutline`, before any other view modifier.
  ///
  /// - Parameter menu: Builds the menu items for a set of identifiers.
  public func outlineContextMenu<MenuContent: View>(
    @ViewBuilder _ menu: @escaping (Set<ID>) -> MenuContent
  ) -> Self {
    var copy = self
    copy.behavior.contextMenu = { AnyView(menu($0)) }
    return copy
  }
}

/// Optional behavior configured through `SnagOutline`'s modifiers.
struct OutlineBehavior<Element: Identifiable> where Element.ID: Sendable {
  var badge: ((Element) -> OutlineBadge?)?
  /// The host's own badge provider, once `badge` answers from `rowValues`.
  var liveBadge: ((Element) -> OutlineBadge?)?
  var isSelectable: ((Element) -> Bool)?
  var primaryAction: ((Set<Element.ID>) -> Void)?
  var contextMenu: ((Set<Element.ID>) -> AnyView)?
  /// The items of a native context menu, set by `outlineContextMenuItems(_:)`, which also sets
  /// `contextMenu` for renderers that show the items as SwiftUI content.
  var contextMenuItems: (@MainActor (Set<Element.ID>) -> [OutlineMenuItem])?
  var canDrag: ((Element) -> Bool)?
  var canReorder: ((Element) -> Bool)?
  var isPinned: ((Element) -> Bool)?
  /// The host's own pin provider, once `isPinned` answers from `rowValues`.
  var liveIsPinned: ((Element) -> Bool)?
  var actionTree: (@MainActor () -> OutlineTree<Element>)?
  var canMoveHierarchy: ((Element) -> Bool)?
  var hierarchyKeyboardShortcuts = true
  var drop: OutlineDropHandler<Element.ID>?
  var duplicateIDs: ((Set<Element.ID>) -> Void)?
  /// The host's `onOutlineDrag(_:)`.
  var dragEvents: ((OutlineDragEvent<Element.ID>) -> Void)?
  /// The host's summary of a drag; see `outlineDragPreview(_:)`.
  var dragPreview: (([Element.ID]) -> AnyView?)?
  var leadingSwipeActions: OutlineSwipeActions<Element.ID>?
  var trailingSwipeActions: OutlineSwipeActions<Element.ID>?
  var emptyContent: (() -> AnyView)?
  var typeSelectText: ((Element) -> String?)?
  var sectionTitle: ((Element) -> String?)?
  var renaming: OutlineRenameHandler<Element>?
  var revealsSelection = true
  var navigation: OutlineNavigationHandler<Element.ID>?
  var rowSizing: ((Element) -> OutlineRowSizing)?
  /// What the content of a content-sized row depends on; `nil` when the host gives no key, so
  /// rows are measured on every update. See `outlineRowSizing(contentKey:_:)`.
  var rowContentKey: ((Element) -> AnyHashable?)?
  /// The accessory of an element's row; `nil` for rows without one.
  var rowAccessory: ((Element) -> AnyView?)?
  /// The host's own providers, once `rowSizing`, `rowContentKey` and `rowAccessory` answer from
  /// `rowValues`.
  var liveRowSizing: ((Element) -> OutlineRowSizing)?
  var liveRowContentKey: ((Element) -> AnyHashable?)?
  var liveRowAccessory: ((Element) -> AnyView?)?
  /// The values asked for since the last update; see `resolvingHostValues()`.
  var rowValues: OutlineRowValues<Element.ID>?
  /// Levels in a compact width; see `outlineDrillDown(path:level:)`.
  var drillDown: OutlineDrillDownHandler<Element>?
  /// Selecting several rows for actions on iOS; see `outlineEditing(_:selection:canSelect:)`.
  var editing: OutlineEditing<Element>?
  /// All selected rows beside the shown element; see `outlineMultipleSelection(_:)`.
  var selectedRows: Binding<Set<Element.ID>>?
  /// Deletes the selected rows from the keyboard; see `outlineDeleteAction(_:)`.
  var deleteAction: ((Set<Element.ID>) -> Void)?
  /// The search field and its matching; see `outlineSearch(text:isPresented:prompt:matches:title:)`.
  var search: OutlineSearch<Element>?

  func canSelect(_ element: Element) -> Bool {
    isSelectable?(element) ?? true
  }

  func isDraggable(_ element: Element) -> Bool {
    canDrag?(element) == true && isPinned?(element) != true
  }
}

/// How an outline binds its selection.
enum OutlineSelection<ID: Hashable> {
  case none
  case single(Binding<ID?>)
  case multiple(Binding<Set<ID>>)
}

/// Shows the host's context menu with an empty set of identifiers for space that holds no row.
/// Rows show their own menu from their hosted content.
///
/// macOS only: on iOS a long press on empty space would lift the whole outline as the menu's
/// preview, which can then be dragged around.
struct EmptySpaceContextMenu<Element: Identifiable>: ViewModifier where Element.ID: Sendable {
  let selection: OutlineSelection<Element.ID>
  let behavior: OutlineBehavior<Element>

  func body(content: Content) -> some View {
    if case .none = selection {
      content
    } else if behavior.contextMenuItems == nil, let menu = behavior.contextMenu {
      // Menu items show in the outline's native menu, which also covers empty space.
      content.contextMenu { menu([]) }
    } else {
      content
    }
  }
}
