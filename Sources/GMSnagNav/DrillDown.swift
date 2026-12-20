import SwiftUI

extension SnagOutline {
  /// Shows one level of the outline at a time in a compact width, such as on iPhone, and opens
  /// containers as levels of their own, like the Files app.
  ///
  /// When its window has a compact horizontal size class — on iPhone, and on iPad in Slide Over
  /// or a narrow Split View, where a `NavigationSplitView` collapses into one stack — the outline
  /// shows the root elements as a list. The sidebar column of an expanded split view on iPad
  /// reports a compact size class too, but keeps the tree. Tapping a
  /// container pushes a new level with its children onto the navigation stack, titled and
  /// decorated by `level`; the back button returns to the level above. Rows have no indentation
  /// and containers show a disclosure indicator at the trailing edge. Tapping a leaf selects it as
  /// before, so `outlineCompactNavigation(selection:column:)` shows its detail on top of the open
  /// levels, and the back button returns to the level the leaf belongs to.
  ///
  /// ```swift
  /// SnagOutline(library.roots, children: \.children, selection: $selection) { item in
  ///   OutlineLabel(item.name, systemImage: item.systemImage)
  /// }
  /// .outlineDrillDown(path: $openFolders) { level in
  ///   level
  ///     .navigationTitle(level.element.name)
  ///     .toolbar { NewItemButton(in: level.element.id) }
  /// }
  /// .navigationTitle("Library")
  /// ```
  ///
  /// The outline brings its own `NavigationStack`, placed inside the column of a
  /// `NavigationSplitView`: modifiers applied to the outline, such as its navigation title and
  /// toolbar, belong to the root level, and each pushed level gets its own from `level`.
  /// The same goes for presentations: a dialog, alert or sheet attached to the outline doesn't
  /// show while a pushed level covers the root level, so present one from the level that shows
  /// the rows it is about.
  ///
  /// The path names the open containers, outermost first. Change it to open or close levels, for
  /// example to restore them. When your app selects an element, or asks to reveal one with
  /// `outlineNavigation(_:onCompletion:)`, the outline opens the levels above it; see
  /// `outlineRevealsSelection(_:)`. Identifiers of containers that are gone, or that no longer
  /// sit below the container before them, end the path: the levels from there on close.
  ///
  /// In a regular window, and on macOS, the outline shows the whole tree as before and
  /// ignores the path. Sections become rows of the root level, built by the row content like
  /// any other element. Badges, row accessories, context menus, swipe actions and renaming work
  /// on every level. A `refreshable(action:)` applied to the outline lets the user pull every
  /// level down to refresh; one applied in `level` replaces it for that level.
  ///
  /// Apply this modifier directly to the `SnagOutline`, before any other view modifier.
  ///
  /// - Parameters:
  ///   - path: The identifiers of the open containers, outermost first. When omitted, the outline
  ///     keeps the path internally and starts at the root level.
  ///   - level: Builds a pushed level from its content, `OutlineLevel`, which is a view itself.
  ///     Add a navigation title and toolbar items here.
  public func outlineDrillDown<LevelContent: View>(
    path: Binding<[ID]>? = nil,
    @ViewBuilder level: @escaping (OutlineLevel<Element>) -> LevelContent
  ) -> Self {
    var copy = self
    copy.behavior.drillDown = OutlineDrillDownHandler(path: path) { AnyView(level($0)) }
    return copy
  }
}

/// One pushed level of an outline in a compact width: the list of a container's children.
///
/// `OutlineLevel` is a view; return it from the closure of `outlineDrillDown(path:level:)` with
/// the navigation title, toolbar and other modifiers of the level.
public struct OutlineLevel<Element: Identifiable>: View {
  /// The container whose children the level shows.
  public let element: Element
  /// Whether the container has no children, for an empty-folder message of your own.
  public let isEmpty: Bool
  let content: AnyView

  /// The list of the level.
  public var body: some View { content }
}

/// The drill-down configuration set by `outlineDrillDown(path:level:)`.
struct OutlineDrillDownHandler<Element: Identifiable> {
  /// The host's path, or `nil` when the outline keeps it.
  let path: Binding<[Element.ID]>?
  let level: (OutlineLevel<Element>) -> AnyView
}

/// Marks the values the outline pushes, so they never meet a destination of the host's own.
struct OutlineLevelValue<ID: Hashable & Sendable>: Hashable, Sendable {
  let id: ID
}

/// What one renderer of a drill-down outline shows, and how it opens and closes levels.
struct OutlineLevelPresentation<ID: Hashable> {
  /// The container whose children the level lists, or `nil` for the root level.
  let container: ID?
  /// Pushes the level of a container shown in this level.
  let open: (ID) -> Void
  /// Returns to the level above; `nil` on the root level.
  let close: (() -> Void)?
}

#if os(iOS)
  /// A navigation stack of levels, one renderer per level, that keeps the path in step with the
  /// host's selection and navigation requests.
  struct OutlineDrillDownStack<Element: Identifiable, RowContent: View>: View
  where Element.ID: Sendable {
    typealias ID = Element.ID

    let tree: OutlineTree<Element>
    let selection: OutlineSelection<ID>
    let expansion: Binding<Set<ID>>
    let behavior: OutlineBehavior<Element>
    let appearance: OutlineAppearance
    let springLoading: SpringLoadingBehavior
    let handler: OutlineDrillDownHandler<Element>
    /// The path in use: the host's or the outline's own.
    let path: Binding<[ID]>
    let rowContent: (Element) -> RowContent

    /// The selection this stack saw last, to open levels only for elements added to it.
    @State private var knownSelection: Set<ID>?
    /// The drag in progress, shared by all levels.
    @State private var dragContext = OutlineDragContext<ID>()
    /// The host's `refreshable(action:)`, passed on to pushed levels explicitly.
    @Environment(\.refresh) private var refresh

    var body: some View {
      let open = tree.validDrillDownPath(path.wrappedValue)
      NavigationStack(
        path: Binding(
          get: { open.map(OutlineLevelValue.init) },
          set: { path.wrappedValue = $0.map(\.id) })
      ) {
        level(nil, open: open)
          .navigationDestination(for: OutlineLevelValue<ID>.self) { value in
            if let element = tree.element(value.id), tree.isExpandable(value.id) {
              handler.level(
                OutlineLevel(
                  element: element, isEmpty: tree.children(of: value.id).isEmpty,
                  content: AnyView(level(value.id, open: open))))
            }
          }
      }
      // Levels whose containers are gone close; the path keeps only what can be shown.
      .onChange(of: open.count < path.wrappedValue.count, initial: true) { _, isStale in
        if isStale { path.wrappedValue = open }
      }
      // A search belongs to the level on top; opening or closing a level ends it.
      .onChange(of: open) {
        guard let search = behavior.search else { return }
        if !search.text.wrappedValue.isEmpty { search.text.wrappedValue = "" }
        if search.isPresented.wrappedValue { search.isPresented.wrappedValue = false }
      }
      // Rows picked while editing belong to the level on top; another level starts afresh.
      .onChange(of: open) {
        if let editing = behavior.activeEditing, !editing.selection.wrappedValue.isEmpty {
          editing.selection.wrappedValue = []
        }
      }
      // Picked rows that leave the level on top, deleted or moved elsewhere, leave the selection.
      .onChange(of: tree.children(of: open.last)) { _, shown in
        guard let editing = behavior.activeEditing else { return }
        let kept = editing.selection.wrappedValue.intersection(shown)
        if kept != editing.selection.wrappedValue { editing.selection.wrappedValue = kept }
      }
      .onChange(of: selectedIDs, initial: true) { _, selected in
        revealAdded(to: selected)
      }
      .onChange(of: behavior.navigation?.request.wrappedValue?.id, initial: true) {
        if let target = behavior.navigation?.request.wrappedValue?.target { show(target) }
      }
    }

    /// One level: its renderer, or the matches of a search on the level on top.
    @ViewBuilder private func level(_ container: ID?, open: [ID]) -> some View {
      if let search = behavior.search {
        Group {
          if container == open.last, let predicate = search.predicate {
            searchResults(below: container, matching: predicate, search: search)
          } else {
            levelRenderer(container, open: open)
          }
        }
        .modifier(OutlineSearchable(search: search))
      } else {
        levelRenderer(container, open: open)
      }
    }

    /// The matches below a level's container as one list, each with its origin. A container
    /// opens its own level; other matches select as usual.
    private func searchResults(
      below container: ID?, matching predicate: @escaping (Element) -> Bool,
      search: OutlineSearch<Element>
    ) -> some View {
      let hits = tree.searchHits(below: container, matching: predicate, title: search.title)
      var origins: [ID: String] = [:]
      for hit in hits { origins[hit.id] = OutlineSearch<Element>.originText(hit.origin) }
      // Containers keep a (hidden) container role so a tap opens their level.
      let results = OutlineTree(
        hits.compactMap { tree.element($0.id) },
        children: { [tree] element in tree.isExpandable(element.id) ? [] : nil })
      var behavior = behavior.searching()
      behavior.revealsSelection = false
      behavior.navigation = nil
      behavior.editing = nil
      behavior.drop = nil
      let presentation = OutlineLevelPresentation(
        container: nil,
        open: { [path, tree] id in
          path.wrappedValue = (tree.drillDownPath(toShow: id) ?? []) + [id]
        },
        close: container.map { container in
          { [path] in
            if let index = path.wrappedValue.firstIndex(of: container) {
              path.wrappedValue = Array(path.wrappedValue.prefix(index))
            }
          }
        })
      return UIKitOutlineRenderer(
        tree: results,
        selection: selection,
        expansion: .constant([]),
        behavior: behavior,
        appearance: appearance,
        springLoading: springLoading,
        level: presentation,
        dragContext: dragContext,
        inheritedRefresh: refresh,
        rowContent: { element in
          rowContent(element).environment(\.outlineSearchOrigin, origins[element.id])
        }
      )
      .overlay {
        if hits.isEmpty {
          ContentUnavailableView.search(text: search.query)
            .allowsHitTesting(false)
        }
      }
    }

    /// The renderer of one level; only the level that shows the target of a pending navigation
    /// request handles it.
    private func levelRenderer(_ container: ID?, open: [ID]) -> some View {
      var behavior = behavior
      // The stack reveals selected elements by opening levels, not by expanding containers.
      behavior.revealsSelection = false
      if let request = behavior.navigation?.request.wrappedValue {
        let handles =
          if let target = request.target {
            tree.contains(target) && tree.parent(of: target) == container
          } else {
            container == open.last
          }
        if !handles { behavior.navigation = nil }
      }
      let presentation = OutlineLevelPresentation(
        container: container,
        open: { [path] id in
          let current = path.wrappedValue
          if let container, let index = current.firstIndex(of: container) {
            path.wrappedValue = Array(current.prefix(index + 1)) + [id]
          } else if container == nil {
            path.wrappedValue = [id]
          }
        },
        close: container.map { container in
          { [path] in
            if let index = path.wrappedValue.firstIndex(of: container) {
              path.wrappedValue = Array(path.wrappedValue.prefix(index))
            }
          }
        })
      return UIKitOutlineRenderer(
        tree: tree,
        selection: selection,
        expansion: expansion,
        behavior: behavior,
        appearance: appearance,
        springLoading: springLoading,
        level: presentation,
        dragContext: dragContext,
        inheritedRefresh: refresh,
        rowContent: rowContent
      )
    }

    private var selectedIDs: Set<ID> {
      switch selection {
      case .none: []
      case .single(let binding): binding.wrappedValue.map { [$0] } ?? []
      case .multiple(let binding): binding.wrappedValue
      }
    }

    /// Opens the levels above the first element the selection gained, in display order.
    ///
    /// A tap selects an element of the level on top, whose path is already open; elements
    /// selected by the app may lie anywhere.
    private func revealAdded(to selected: Set<ID>) {
      let added = knownSelection.map { selected.subtracting($0) } ?? selected
      knownSelection = selected
      guard behavior.revealsSelection,
        let target = added.filter(tree.contains).min(by: {
          tree.indexPath(of: $0).lexicographicallyPrecedes(tree.indexPath(of: $1))
        })
      else { return }
      show(target)
    }

    /// Opens the levels above `id`, so that its level is on top.
    private func show(_ id: ID) {
      guard let target = tree.drillDownPath(toShow: id),
        tree.validDrillDownPath(path.wrappedValue) != target
      else { return }
      path.wrappedValue = target
    }
  }
#endif
