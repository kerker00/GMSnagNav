import GMSnagNav
import SwiftUI

/// The library sidebar, built with `SnagOutline`.
///
/// Selection and expansion are plain bindings owned by the app: the expand and collapse commands
/// and the "reveal new item" behavior simply change the `expansion` set.
///
/// Searching is `outlineSearch`: the outline shows the matches and the folders that lead to them,
/// one list per level on iPhone, and turns dragging off. Shift-Command-F shows and hides the field.
///
/// On macOS, the sidebar's actions sit in a bottom bar, following Mario Guzmán's sidebar
/// guidelines: the toolbar above a sidebar keeps only the sidebar toggle. On iOS they stay in the
/// navigation bar, as usual there.
struct SidebarView: View {
  @Environment(Library.self) private var library
  @Binding var selection: LibraryItem.ID?
  /// Every selected item while multiple selection is on; `selection` holds it when there is one.
  @Binding var selectedIDs: Set<LibraryItem.ID>
  /// Whether the user can select several items, from the demo's settings; never on iPhone, where
  /// a tap opens the row.
  let allowsMultipleSelection: Bool
  /// Whether the window is compact, so the outline shows one level at a time.
  let isCompact: Bool
  @Binding var navigationRequest: OutlineNavigationRequest<LibraryItem.ID>?
  @State private var pendingNavigation: OutlineNavigationRequest<LibraryItem.ID>?
  @Binding var expansion: Set<LibraryItem.ID>
  @Binding var searchText: String
  @Binding var isSearchShown: Bool
  @Binding var renamingID: LibraryItem.ID?
  let outlineActions: OutlineActions<LibraryItem>
  let menuAvailability: () -> Bool
  let onActionResult: (OutlineActionResult<LibraryItem.ID>) -> Void
  let onError: (Error) -> Void
  @Environment(\.locale) private var locale

  @State private var didSetInitialExpansion = false
  @State private var openedDocument: String?
  /// Items waiting for the user to confirm their deletion, because they contain other items.
  @State private var pendingDeletion: [LibraryItem.ID] = []
  /// The item being renamed in its row.
  @AppStorage("foldersSelectable") private var foldersSelectable = true
  @AppStorage("outlineStyle") private var style = DemoOutlineStyle.automatic
  @AppStorage("indentationStep") private var indentationStep = IndentationStep.regular
  @AppStorage("showsBadges") private var showsBadges = true
  @AppStorage("showsDetails") private var showsDetails = false
  @AppStorage("largeRows") private var largeRows = false
  @AppStorage("multipleSelection") private var multipleSelection = false
  @AppStorage("summaryDragPreview") private var summaryDragPreview = true
  /// The latest drag of rows, shown at the bottom of the sidebar.
  @State private var dragEvent: OutlineDragEvent<LibraryItem.ID>?
  /// The item whose information the row's info button shows.
  @State private var infoItem: LibraryItem.ID?
  /// When pull to refresh last finished, shown below the outline on iOS.
  @State private var lastRefresh: Date?
  /// iOS: whether the user is picking rows for Move and Delete, like Select in the Files app.
  @State private var isEditing = false
  /// The rows picked while editing.
  @State private var picked: Set<LibraryItem.ID> = []
  /// The folders open as levels of their own in a compact width, outermost first.
  @State private var drillDownPath: [LibraryItem.ID] = []

  var body: some View {
    outline
      // iOS: pulling the list down, on every level, runs this; the spinner shows until it ends.
      .refreshable { await refresh() }
      .modifier(DemoLayoutDirection())
      // The app changes the single selection, for example to select a new item: the multiple
      // selection follows. Only while it is in use: writing it on every click would update the
      // whole window a second time.
      .onChange(of: selection) { _, selected in
        // On macOS, `outlineMultipleSelection` keeps the rows in step itself.
        guard allowsMultipleSelection, !Self.isMac else { return }
        if let selected {
          if selectedIDs != [selected] { selectedIDs = [selected] }
        } else if selectedIDs.count == 1 {
          selectedIDs = []
        }
      }
      .onChange(of: allowsMultipleSelection) { _, allows in
        selectedIDs = allows ? Set([selection].compactMap { $0 }) : []
      }
      .alert(
        "Info", isPresented: Binding(get: { infoItem != nil }, set: { if !$0 { infoItem = nil } }),
        presenting: infoItem
      ) { _ in
        Button("OK", role: .cancel) {}
      } message: { id in
        Text(library.path(to: id).joined(separator: " › "))
      }
      .onChange(of: navigationRequest, initial: true) {
        guard let navigationRequest else { return }
        // Navigation from the detail intentionally returns to the complete library. Pass the
        // request to the outline only in the update that also contains the unfiltered tree.
        searchText = ""
        pendingNavigation = navigationRequest
        self.navigationRequest = nil
      }
      .focusedSceneValue(\.sidebarActions, actions)
      .onAppear {
        // Start with the top-level folders open — once. On iPhone the sidebar appears again after
        // every navigation back, and must keep the user's expansion then.
        guard !didSetInitialExpansion else { return }
        didSetInitialExpansion = true
        expansion = Set(library.roots.filter(\.isFolder).map(\.id))
      }
      .onChange(of: foldersSelectable) {
        if !foldersSelectable, let selection, library.item(selection)?.isFolder == true {
          self.selection = nil
        }
      }
      #if os(iOS)
        .toolbar {
          editingToolbar
          if !isEditing {
            ToolbarItemGroup {
              Menu {
                optionsMenuContent
              } label: {
                Label("Outline", systemImage: "list.bullet.indent")
              }
              Menu {
                addMenuContent
              } label: {
                Label("Add", systemImage: "plus")
              }
            }
          }
        }
      #endif
      .alert(
        "Opened \"\(openedDocument ?? "")\"",
        isPresented: Binding(
          get: { openedDocument != nil },
          set: { if !$0 { openedDocument = nil } })
      ) {
        // Not a cancel button: Return dismisses only the alert's default button.
        Button("OK") {}
      } message: {
        Text("A real app would open the document here.")
      }
      // A dialog of the root level doesn't show while a pushed level covers it: in a compact
      // width, the level that shows the items asks.
      .deleteConfirmation(
        pending: $pendingDeletion, isShown: !isCompact || pendingLevel == nil, delete: delete
      )
      // The end of a drag stays visible for a moment, then the bar shows the version again.
      .task(id: dragEvent) {
        guard case .ended = dragEvent, (try? await Task.sleep(for: .seconds(3))) != nil else {
          return
        }
        dragEvent = nil
      }
      #if os(macOS)
        .safeAreaBar(edge: .bottom, spacing: 0) { bottomBar }
      #else
        .safeAreaInset(edge: .bottom) {
          Text(dragStatus ?? footerText)
          .font(.footnote)
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity)
          .padding(8)
        }
      #endif
  }

  private static var isMac: Bool {
    #if os(macOS)
      true
    #else
      false
    #endif
  }

  /// Whether rows offer a context menu; UI tests of dragging launch without it.
  private static let showsContextMenus = !CommandLine.arguments.contains("-disable-context-menus")

  /// The sidebar's actions for the menu bar.
  private var actions: SidebarActions {
    var delete: (() -> Void)?
    if !deletableIDs.isEmpty {
      delete = { deleteSelection() }
    }
    return SidebarActions(
      newSection: { newSection() }, newFolder: { newFolder() }, newDocument: { newDocument() },
      deleteSelection: delete,
      toggleSearch: { isSearchShown.toggle() },
      expandAll: { expandAll() }, collapseAll: { collapseAll() },
      pinsLeadingRows: Binding(
        get: { library.pinsLeadingRows }, set: { library.pinsLeadingRows = $0 }))
  }

  private var versionText: String { "GMSnagNav \(GMSnagNav.version)" }

  /// What the latest drag of rows did, while the bar shows it.
  private var dragStatus: String? {
    switch dragEvent {
    case nil:
      nil
    case .began(let ids):
      "Dragging \(Self.count(ids))"
    case .ended(let ids, .performed(.move)):
      "Moved \(Self.count(ids))"
    case .ended(let ids, .performed(.copy)):
      "Copied \(Self.count(ids))"
    case .ended(_, .rejected):
      "Drop Rejected"
    case .ended(_, .notDropped):
      "Not Dropped"
    }
  }

  private static func count(_ ids: [LibraryItem.ID]) -> String {
    ids.count == 1 ? "1 Item" : "\(ids.count) Items"
  }

  private var footerText: String {
    guard let lastRefresh else { return versionText }
    return "\(versionText) · Updated \(lastRefresh.formatted(date: .omitted, time: .shortened))"
  }

  #if os(iOS)
    /// Select and Done, and Move and Delete for the picked rows at the bottom, like the Files app.
    private var editingToolbar: OutlineEditingToolbar<LibraryItem.ID> {
      OutlineEditingToolbar(isEditing: $isEditing, selection: $picked, locale: locale) { ids in
        [
          .menu("Move", systemImage: "folder", children: transferMenus(for: ids)),
          .divider,
          .action("Delete", systemImage: "trash", role: .destructive) {
            requestDelete(Array(ids))
          },
        ]
      }
    }
  #endif

  /// Stands in for loading the library again, such as from a server.
  private func refresh() async {
    // A cancelled refresh, such as of a level the user left, loads nothing.
    guard (try? await Task.sleep(for: .seconds(1))) != nil else { return }
    lastRefresh = .now
  }

  /// Expanding, collapsing and the settings the demo offers for the outline.
  @ViewBuilder private var optionsMenuContent: some View {
    @Bindable var library = library
    Button("Expand All", systemImage: "arrow.down.right.and.arrow.up.left", action: expandAll)
    Button("Collapse All", systemImage: "arrow.up.left.and.arrow.down.right", action: collapseAll)
    Divider()
    Toggle("Folders Are Selectable", isOn: $foldersSelectable)
    Toggle("Show Badges", isOn: $showsBadges)
    Toggle("Show Details", isOn: $showsDetails)
    Toggle("Pin Leading Rows", isOn: $library.pinsLeadingRows)
    Toggle("Multiple Selection", isOn: $multipleSelection)
    Toggle("Summary Drag Preview", isOn: $summaryDragPreview)
    Divider()
    Picker("Style", selection: $style) {
      ForEach(DemoOutlineStyle.allCases) { Text($0.title).tag($0) }
    }
    Picker("Indentation", selection: $indentationStep) {
      ForEach(IndentationStep.allCases) { Text($0.title).tag($0) }
    }
    #if os(macOS)
      Toggle("Large Rows (AppKit)", isOn: $largeRows)
    #endif
  }

  @ViewBuilder private var addMenuContent: some View {
    Button("New Section", systemImage: "rectangle.stack.badge.plus", action: newSection)
    Button("New Folder", systemImage: "folder.badge.plus", action: newFolder)
    Button("New Document", systemImage: "doc.badge.plus", action: newDocument)
  }

  #if os(macOS)
    /// The sidebar's bottom bar: 32 points tall with its separator, borderless 31 × 18 point
    /// buttons 1 point apart, 8 points from the edges, and a small secondary label.
    private var bottomBar: some View {
      VStack(spacing: 0) {
        Divider()
        HStack(spacing: 1) {
          Menu {
            addMenuContent
          } label: {
            Image(systemName: "plus")
          }
          .menuStyle(.button)
          .menuIndicator(.hidden)
          .frame(width: 31, height: 18)
          .help("Add a section, folder or document")
          .accessibilityLabel("Add")

          Button(action: deleteSelection) {
            Image(systemName: "minus")
              .frame(width: 31, height: 18)
          }
          .disabled(deletableIDs.isEmpty)
          .help("Delete the selected items")
          .accessibilityLabel("Delete")

          Button {
            isSearchShown.toggle()
          } label: {
            Image(systemName: "magnifyingglass")
              .frame(width: 31, height: 18)
          }
          .help("Search the library (⇧⌘F)")
          .accessibilityLabel("Search")

          Spacer()
          Text(dragStatus ?? versionText)
            .font(.caption)
            .foregroundStyle(.secondary)
          Spacer()

          Menu {
            optionsMenuContent
          } label: {
            Image(systemName: "ellipsis.circle")
          }
          .menuStyle(.button)
          .menuIndicator(.hidden)
          .frame(width: 31, height: 18)
          .help("Outline options")
          .accessibilityLabel("Outline Options")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 8)
        .frame(height: 31)
      }
    }
  #endif

  private var isSearching: Bool {
    !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  /// The items whose names match the search, and the folders that lead to them; for the badges,
  /// which count only matching items while searching.
  private var matchingIDs: Set<LibraryItem.ID> {
    let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    var result: Set<LibraryItem.ID> = []
    func visit(_ items: [LibraryItem]) -> Bool {
      var found = false
      for item in items {
        let childMatches = visit(item.children ?? [])
        if childMatches || item.name.localizedStandardContains(query) {
          result.insert(item.id)
          found = true
        }
      }
      return found
    }
    _ = visit(library.roots)
    return result
  }

  /// The folders a document is in, with "Show Details"; `nil` for other rows.
  private func subtitle(for item: LibraryItem) -> String? {
    guard showsDetails, item.kind == .document else { return nil }
    let folders = library.path(to: item.id).dropLast()
    return folders.isEmpty ? "Library" : folders.joined(separator: " › ")
  }

  #if os(macOS)
    private static let detailRowHeight: CGFloat = 44
  #else
    private static let detailRowHeight: CGFloat = 56
  #endif

  private func row(_ item: LibraryItem) -> some View {
    OutlineLabel(
      item.name, subtitle: subtitle(for: item),
      systemImage: library.isPinned(item.id) ? "pin.fill" : item.systemImage
    )
    .accessibilityIdentifier("sidebar-row-\(item.name)")
  }

  private var outline: some View {
    let matches = isSearching ? matchingIDs : nil
    let roots = library.roots
    let children: (LibraryItem) -> [LibraryItem]? = \.children
    let expansion = $expansion
    // The same outline either way; only the kind of selection differs. macOS keeps single
    // selection and adds Command- and Shift-click with `outlineMultipleSelection`, so the detail
    // keeps showing; iPad selects several rows with a set.
    #if os(macOS)
      let single = SnagOutline(
        roots, children: children, selection: $selection, expansion: expansion, rowContent: row)
      let base = allowsMultipleSelection ? single.outlineMultipleSelection($selectedIDs) : single
    #else
      let base =
        allowsMultipleSelection
        ? SnagOutline(
          roots, children: children, selection: multipleSelectionBinding, expansion: expansion,
          rowContent: row)
        : SnagOutline(
          roots, children: children, selection: $selection, expansion: expansion, rowContent: row)
    #endif
    let outline =
      base
      .outlineSearch(text: $searchText, isPresented: $isSearchShown, prompt: "Search") {
        item, text in
        item.name.localizedStandardContains(text)
      } title: { item in
        item.name
      }
      // Delete, Forward Delete and Command-Delete while the outline has the focus.
      .outlineDeleteAction { ids in requestDelete(Array(ids)) }
      // iPhone: one folder at a time, like the Files app; each folder gets its own title and +.
      .outlineDrillDown(path: $drillDownPath) { level in
        level
          .navigationTitle(level.element.name)
          .deleteConfirmation(
            pending: $pendingDeletion, isShown: isCompact && pendingLevel == level.element.id,
            delete: delete
          )
          .overlay {
            if level.isEmpty {
              ContentUnavailableView(
                "Empty Folder", systemImage: "folder",
                description: Text("Use + to add a folder or document."))
            }
          }
          .toolbar {
            #if os(iOS)
              editingToolbar
            #endif
            if !isEditing {
              ToolbarItem {
                Menu {
                  Button("New Folder", systemImage: "folder.badge.plus") {
                    add(.folder("New Folder"), near: level.element.id)
                  }
                  Button("New Document", systemImage: "doc.badge.plus") {
                    add(.document("New Document"), near: level.element.id)
                  }
                } label: {
                  Label("Add", systemImage: "plus")
                }
              }
            }
          }
          #if os(iOS)
            // While picking rows, Done ends editing; the way back returns with it.
            .navigationBarBackButtonHidden(isEditing)
          #endif
      }
      // iOS: Select shows a circle in each row; tapping rows picks them for Move and Delete.
      .outlineEditing(isEditing, selection: $picked)
      .outlineBadge { showsBadges ? badge(for: $0, matches: matches) : nil }
      // "Show Details": documents show their folder below the name and an info button, in rows
      // as tall as their content. On macOS, the key spares measuring rows whose name and folder
      // did not change.
      .outlineRowSizing(contentKey: { item in [item.name, subtitle(for: item)] }) { item in
        subtitle(for: item) == nil ? .native : .content(minimumHeight: Self.detailRowHeight)
      }
      .outlineRowAccessory { item in
        if showsDetails, item.kind == .document {
          Button("Show Info for \(item.name)", systemImage: "info.circle") { infoItem = item.id }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .accessibilityIdentifier("sidebar-info-\(item.name)")
        }
      }
      .outlineNavigation($pendingNavigation) { _, result in
        if result == .elementNotFound {
          onError(LibraryNavigationError.itemNotFound)
        }
      }
      .outlineSelectable { item in foldersSelectable || !item.isFolder }
      // Top-level sections, like "Favorites" in the Finder; the outline draws their headers.
      .outlineSections { item in item.isSection ? item.name : nil }
      // Renaming in the row: from the context menu, and on macOS with Return, as in the Finder.
      // Sections are never selected, so this is their only way to be renamed.
      .outlineRenaming($renamingID) { id, name in library.rename(id, to: name) }
      // macOS: typing letters selects the next matching row, as in the Finder.
      .outlineTypeSelect { item in item.name }
      // UI tests of dragging turn the menu off: on iOS, the menu shares the long press with
      // dragging, and synthesized touches cannot tell the two apart reliably.
      .outlineContextMenuItems { ids in Self.showsContextMenus ? menuItems(for: ids) : [] }
      // iOS only: swiping a row to the left deletes it, like in Mail.
      .outlineSwipeActions { id in
        [.action("Delete", systemImage: "trash", role: .destructive) { requestDelete([id]) }]
      }
      .outlineStyle(style.outlineStyle)
      .outlineIndentation(indentationStep.width)
      .outlineDraggable { _ in !isSearching }
      // One image for the whole drag, such as "3 Items", instead of an image of every row.
      .outlineDragPreview { ids in
        summaryDragPreview ? DragSummary(items: ids.compactMap(library.item)) : nil
      }
      // The bar at the bottom shows what the latest drag did.
      .onOutlineDrag { event in dragEvent = event }
      .outlineReorderable { _ in !isSearching }
      .outlineHierarchyMovable { _ in !isSearching }
      .outlinePinned { library.isPinned($0.id) }
      .onOutlineDrop(outlineActions)
      // Lets drops onto the root level and the empty-space menu through, unlike a plain overlay.
      .outlineEmptyContent { [isSearching, searchText] in
        if isSearching {
          ContentUnavailableView.search(text: searchText)
        } else {
          ContentUnavailableView(
            "No Items", systemImage: "folder",
            description: Text("Use + to add a folder or document."))
        }
      }

    #if os(macOS)
      // On iOS a tap selects and navigates; also opening documents on every tap would get in
      // the way, so the demo's primary action is macOS only.
      return
        outline
        .outlinePrimaryAction(open)
        // The AppKit escape hatch: anything GMSnagNav does not offer as a modifier.
        .outlineAppKitConfiguration { [largeRows] outlineView in
          outlineView.rowSizeStyle = largeRows ? .large : .default
        }
    #else
      return outline
    #endif
  }

  /// Examples of each accessory. No synchronization is performed by the demo.
  ///
  /// While searching, folders count only their matching items, which are the ones shown.
  private func badge(for item: LibraryItem, matches: Set<LibraryItem.ID>?) -> OutlineBadge? {
    switch item.status {
    case .none:
      guard let children = item.children else { return nil }
      let count = children.filter { matches?.contains($0.id) ?? true }.count
      return .count(count, accessibilityLabel: count == 1 ? "1 item" : "\(count) items")
    case .new: return .text("New")
    case .unread: return .dot(accessibilityLabel: "Unread")
    case .warning:
      return .symbol(
        systemImage: "exclamationmark.triangle.fill", accessibilityLabel: "Needs Attention",
        tint: .orange)
    case .syncing: return .progress(nil, accessibilityLabel: "Syncing")
    case .uploading: return .progress(0.4, accessibilityLabel: "Uploading")
    case .synced:
      return .symbol(systemImage: "checkmark.circle", accessibilityLabel: "Synced", tint: .green)
    }
  }

  /// The context menu: adding, moving and deleting for one item, bulk delete for several, and
  /// adding at the root level when the menu opens on empty space. Adding and deleting are also in
  /// the bottom bar, as the sidebar guidelines ask for commonly used actions.
  ///
  /// Built from items, it shows as a native menu on both platforms; on iOS, UIKit then shares the
  /// long press between the menu and dragging.
  private func menuItems(for ids: Set<LibraryItem.ID>) -> [OutlineMenuItem] {
    switch ids.count {
    case 0:
      return addMenuItems(near: nil)
    case 1:
      guard let id = ids.first else { return [] }
      return addMenuItems(near: id) + [
        .divider,
        .action("Rename", systemImage: "pencil") { renamingID = id },
      ] + transferMenus(for: ids) + [
        .divider,
        .action("Delete", systemImage: "trash", role: .destructive) { requestDelete([id]) },
      ]
    default:
      return transferMenus(for: ids) + [
        .action("Delete \(ids.count) Items", systemImage: "trash", role: .destructive) {
          requestDelete(Array(ids))
        }
      ]
    }
  }

  private func transferMenus(for ids: Set<LibraryItem.ID>) -> [OutlineMenuItem] {
    [OutlineDropOperation.move, .copy].map { operation in
      .menu(
        operation == .move ? "Move to" : "Copy to",
        systemImage: operation == .move ? "folder" : "doc.on.doc",
        children: outlineActions.destinationItems(
          for: ids, operation: operation, expanded: { expansion },
          isAvailable: { menuAvailability() && !isSearching && renamingID == nil },
          locale: locale, onCompletion: onActionResult
        ) { $0.name })
    }
  }

  /// "New Folder" and "New Document", adding into `id` if it is a folder, and next to it otherwise.
  private func addMenuItems(near id: LibraryItem.ID?) -> [OutlineMenuItem] {
    [
      .action("New Section", systemImage: "rectangle.stack.badge.plus") { newSection() },
      .action("New Folder", systemImage: "folder.badge.plus") {
        add(.folder("New Folder"), near: id)
      },
      .action("New Document", systemImage: "doc.badge.plus") {
        add(.document("New Document"), near: id)
      },
    ]
  }

  /// Double-click: folders toggle their expansion, documents are "opened".
  private func open(_ ids: Set<LibraryItem.ID>) {
    for id in ids {
      guard let item = library.item(id) else { continue }
      if item.isFolder {
        if expansion.contains(id) { expansion.remove(id) } else { expansion.insert(id) }
      } else {
        openedDocument = item.name
      }
    }
  }

  private func expandAll() {
    expansion = Set(library.allFolders.map(\.item.id))
  }

  private func collapseAll() {
    expansion = []
  }

  /// Adds a section at the end of the top level and asks for its name; sections are never
  /// selected, so they cannot be renamed in the detail view.
  private func newSection() {
    let id = library.add(.section("New Section"), into: nil)
    expansion.insert(id)
    renamingID = id
  }

  private func newFolder() {
    add(.folder("New Folder"), near: selection)
  }

  private func newDocument() {
    add(.document("New Document"), near: selection)
  }

  /// The folder whose level shows the items waiting for confirmation; `nil` for the root level.
  private var pendingLevel: LibraryItem.ID? {
    pendingDeletion.first.flatMap(library.parent(of:))
  }

  /// Deletes the items right away, or asks first if any of them contains other items.
  private func requestDelete(_ ids: [LibraryItem.ID]) {
    if library.needsDeleteConfirmation(ids) {
      pendingDeletion = ids
    } else {
      delete(ids)
    }
  }

  private func delete(_ ids: [LibraryItem.ID]) {
    for id in ids {
      library.delete(id)
      if selection == id { selection = nil }
      selectedIDs.remove(id)
    }
  }

  /// What Delete removes: every selected item, or the single selection.
  private var deletableIDs: [LibraryItem.ID] {
    if selectedIDs.count > 1 { return Array(selectedIDs) }
    return selection.map { [$0] } ?? []
  }

  private func deleteSelection() {
    guard !deletableIDs.isEmpty else { return }
    requestDelete(deletableIDs)
  }

  /// The outline's multiple selection, kept in step with the single `selection` the detail and
  /// the iPhone navigation follow: it holds the item when exactly one is selected.
  private var multipleSelectionBinding: Binding<Set<LibraryItem.ID>> {
    Binding(
      get: { selectedIDs },
      set: { ids in
        selectedIDs = ids
        selection = ids.count == 1 ? ids.first : nil
      })
  }

  /// Adds the item into `id` if it is a folder and next to it otherwise, or at the root level for
  /// `nil`, then selects the new item and lets the user name it, as in the Finder. The outline
  /// reveals the selected item by itself, opening a collapsed folder.
  private func add(_ item: LibraryItem, near id: LibraryItem.ID?) {
    let folder = id.flatMap { library.item($0)?.isFolder == true ? $0 : library.parent(of: $0) }
    selection = library.add(item, into: folder)
    renamingID = item.id
  }
}

private enum LibraryNavigationError: LocalizedError {
  case itemNotFound

  var errorDescription: String? { "This item is no longer in the library." }
}

/// The styles offered in the demo's Outline menu, storable in `@AppStorage`.
enum DemoOutlineStyle: String, CaseIterable, Identifiable {
  case automatic
  case sidebar
  case plain

  var id: Self { self }

  var title: String {
    switch self {
    case .automatic: "Automatic"
    case .sidebar: "Sidebar"
    case .plain: "Plain"
    }
  }

  var outlineStyle: SnagOutlineStyle {
    switch self {
    case .automatic: .automatic
    case .sidebar: .sidebar
    case .plain: .plain
    }
  }
}

/// The indentation steps offered in the demo's Outline menu, relative to each platform's default.
enum IndentationStep: String, CaseIterable, Identifiable {
  case compact
  case regular
  case wide

  var id: Self { self }

  var title: String {
    switch self {
    case .compact: "Compact"
    case .regular: "Regular"
    case .wide: "Wide"
    }
  }

  var width: CGFloat {
    #if os(macOS)
      let regular: CGFloat = 14
    #else
      let regular: CGFloat = 24
    #endif
    switch self {
    case .compact: return regular * 0.7
    case .regular: return regular
    case .wide: return regular * 1.6
    }
  }
}
