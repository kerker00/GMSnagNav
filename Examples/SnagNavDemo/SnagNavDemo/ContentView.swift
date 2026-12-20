import GMSnagNav
import SwiftUI

struct ContentView: View {
  @Environment(Library.self) private var library
  @State private var selection: LibraryItem.ID?
  /// Every selected item while multiple selection is on.
  @State private var selectedIDs: Set<LibraryItem.ID> = []
  @AppStorage("multipleSelection") private var multipleSelection = false
  #if os(iOS)
    /// The window's width class: outside the split view, so a sidebar column does not count.
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
  #endif
  @State private var errorMessage: String?
  /// Which column a collapsed split view shows, such as on iPhone.
  @State private var compactColumn = NavigationSplitViewColumn.sidebar
  @State private var columnVisibility = NavigationSplitViewVisibility.all
  @State private var navigationRequest: OutlineNavigationRequest<LibraryItem.ID>?
  @State private var expansion: Set<LibraryItem.ID> = []
  @State private var searchText = ""
  /// Whether the search field is shown; Shift-Command-F and the bottom bar toggle it on macOS.
  @State private var isSearchShown = false
  @State private var renamingID: LibraryItem.ID?
  @State private var menuActive = false
  @State private var menuGeneration = UUID()

  var body: some View {
    Group {
      if CommandLine.arguments.contains("-ui-testing"),
        CommandLine.arguments.contains("-sidebar-only")
      {
        // Audit the real sidebar independently of the demo's navigation and detail views.
        sidebar
          .frame(width: 320)
      } else {
        splitView
      }
    }
    .onAppear {
      menuActive = true
      menuGeneration = UUID()
      if expansion.isEmpty { expansion = library.initialExpansion }
    }
    .onDisappear { menuActive = false }
    .onChange(of: ObjectIdentifier(library)) { menuGeneration = UUID() }
  }

  private var outlineActions: OutlineActions<LibraryItem> {
    OutlineActions(
      data: { library.roots }, children: \.children,
      isPinned: { library.isPinned($0.id) },
      validate: library.dropResult(for:), perform: performModelChange)
  }

  private var menuAvailability: () -> Bool {
    let generation = menuGeneration
    return {
      menuActive && menuGeneration == generation
    }
  }

  /// Multiple selection, if the setting is on; never on iPhone, where a tap opens the row.
  private var allowsMultipleSelection: Bool {
    #if os(iOS)
      multipleSelection && horizontalSizeClass != .compact
    #else
      multipleSelection
    #endif
  }

  /// Whether the window is compact, such as on iPhone.
  private var isCompact: Bool {
    #if os(iOS)
      horizontalSizeClass == .compact
    #else
      false
    #endif
  }

  private var sidebar: some View {
    SidebarView(
      selection: $selection, selectedIDs: $selectedIDs,
      allowsMultipleSelection: allowsMultipleSelection, isCompact: isCompact,
      navigationRequest: $navigationRequest,
      expansion: $expansion,
      searchText: $searchText, isSearchShown: $isSearchShown, renamingID: $renamingID,
      outlineActions: outlineActions,
      menuAvailability: menuAvailability, onActionResult: handleAction, onError: show)
  }

  private var splitView: some View {
    NavigationSplitView(columnVisibility: $columnVisibility, preferredCompactColumn: $compactColumn)
    {
      sidebar
        .navigationTitle("Library")
        #if os(macOS)
          .navigationSplitViewColumnWidth(min: 225, ideal: 260, max: 400)
        #endif
    } detail: {
      if let selection, library.item(selection) != nil {
        // A fresh detail view per item, so its state starts from the selected item.
        ItemDetailView(
          itemID: selection, outlineActions: outlineActions, expanded: { expansion },
          menuAvailability: menuAvailability, onActionResult: handleAction, onError: show
        ) {
          navigationRequest = .reveal(selection, focus: true)
          columnVisibility = .all
          compactColumn = .sidebar
        }
        .id(selection)
      } else if selectedIDs.count > 1 {
        ContentUnavailableView(
          "\(selectedIDs.count) Items Selected", systemImage: "square.stack",
          description: Text("Drag them, or use the context menu.")
        )
        .navigationTitle("Library")
      } else {
        ContentUnavailableView(
          "No Selection", systemImage: "sidebar.left",
          description: Text("Select an item in the sidebar.")
        )
        // The window shows the current section, never the app's name.
        .navigationTitle("Library")
        #if os(macOS)
          .navigationSubtitle(itemCountText(library.itemCount))
        #endif
      }
    }
    // On iPhone: open the detail for a selection, clear the selection on the way back.
    .outlineCompactNavigation(selection: $selection, column: $compactColumn)
    // Deleting the selected item, or a folder around it, ends the selection, so Delete and the
    // bottom bar don't act on an item that is gone.
    .onChange(of: library.roots) {
      if let selection, library.item(selection) == nil { self.selection = nil }
      selectedIDs = selectedIDs.filter { library.item($0) != nil }
    }
    .alert(
      "Action Failed",
      isPresented: Binding(
        get: { errorMessage != nil },
        set: { if !$0 { errorMessage = nil } })
    ) {
      // Not a cancel button: Return dismisses only the alert's default button.
      Button("OK") {}
    } message: {
      Text(errorMessage ?? "")
    }
  }

  private func itemCountText(_ count: Int) -> String {
    count == 1 ? "1 item" : "\(count) items"
  }

  private func show(_ error: Error) {
    errorMessage = error.localizedDescription
  }

  private func performModelChange(
    _ proposal: OutlineDropProposal<LibraryItem.ID>, _ operation: OutlineDropOperation
  ) -> Bool {
    do {
      try library.performDrop(proposal, operation: operation)
      if let parent = proposal.target.parent { expansion.insert(parent) }
      return true
    } catch {
      show(error)
      return false
    }
  }

  private func handleAction(_ result: OutlineActionResult<LibraryItem.ID>) {
    switch result {
    case .completed(let proposal, .move):
      guard let selection else { return }
      var current: LibraryItem.ID? = selection
      while let id = current {
        if proposal.draggedIDs.contains(id) {
          navigationRequest = .reveal(selection)
          return
        }
        current = library.parent(of: id)
      }
    case .completed, .failed: break
    case .sourceUnavailable: errorMessage = "The selected items changed. Open the menu again."
    case .targetUnavailable: errorMessage = "The destination no longer exists. Open the menu again."
    case .unavailable: errorMessage = "This action is no longer available."
    case .rejected: errorMessage = "These items cannot be transferred to that destination."
    }
  }
}

#Preview {
  ContentView()
    .environment(Library())
}
