import Foundation
import GMSnagNav
import Observation

/// The demo app's store: the single source of truth for the tree and every mutation of it.
///
/// This is the part a host app always owns. GMSnagNav reports *what* was dropped *where*; deciding
/// whether that is allowed and performing the change happens here — exactly like a Core Data or
/// SwiftData store would do it in a real app.
@Observable
final class Library {
  enum MoveError: LocalizedError {
    case itemNotFound
    case targetIsNotAFolder
    case wouldCreateCycle
    case sectionsStayAtTopLevel
    case itemIsPinned

    var errorDescription: String? {
      switch self {
      case .itemNotFound: "The item no longer exists."
      case .targetIsNotAFolder: "Items can only be moved into folders."
      case .wouldCreateCycle: "A folder cannot be moved into itself or one of its subfolders."
      case .sectionsStayAtTopLevel: "Sections can only be at the top level."
      case .itemIsPinned: "Unpin leading rows before moving this item."
      }
    }
  }

  private(set) var roots: [LibraryItem] {
    didSet { lookup = nil }
  }
  /// Where every item is, built on first use after a change. Menus and drag validation ask for
  /// items once per destination, so a search of the whole tree per question adds up: with
  /// 10,000 items and a thousand folders, one "Move to" menu took about two seconds.
  @ObservationIgnored private var lookup: [LibraryItem.ID: Entry]?
  private(set) var pinnedIDs: Set<LibraryItem.ID> = []
  /// The folders the sidebar opens with, such as every folder of a generated benchmark library.
  var initialExpansion: Set<LibraryItem.ID> = []

  /// Demonstrates pinning at two levels without giving the package a second ordering model.
  var pinsLeadingRows: Bool {
    get { !pinnedIDs.isEmpty }
    set {
      pinnedIDs =
        newValue
        ? Set([roots.first?.id, roots.first?.children?.first?.id].compactMap { $0 }) : []
    }
  }

  func isPinned(_ id: LibraryItem.ID) -> Bool { pinnedIDs.contains(id) }

  init(roots: [LibraryItem] = Library.sample) {
    self.roots = roots
  }

  // MARK: Queries

  func item(_ id: LibraryItem.ID) -> LibraryItem? {
    entries[id]?.item
  }

  /// The number of items in the whole library.
  var itemCount: Int {
    func count(_ items: [LibraryItem]) -> Int {
      items.reduce(items.count) { $0 + count($1.children ?? []) }
    }
    return count(roots)
  }

  /// The number of items inside the item, at any depth; 0 for documents and empty folders.
  func descendantCount(of id: LibraryItem.ID) -> Int {
    func count(_ items: [LibraryItem]) -> Int {
      items.reduce(items.count) { $0 + count($1.children ?? []) }
    }
    return count(item(id)?.children ?? [])
  }

  /// Whether deleting the items would also delete items inside them.
  ///
  /// Sections never need it: deleting one keeps its items, see `delete(_:)`.
  func needsDeleteConfirmation(_ ids: [LibraryItem.ID]) -> Bool {
    ids.contains { item($0)?.isSection == false && descendantCount(of: $0) > 0 }
  }

  /// The folder that contains the item, or `nil` at the root level.
  func parent(of id: LibraryItem.ID) -> LibraryItem.ID? {
    entries[id]?.parent
  }

  /// The names from the root down to the item, e.g. `["Work", "Clients", "Brief.md"]`.
  func path(to id: LibraryItem.ID) -> [String] {
    var names: [String] = []
    var current: LibraryItem.ID? = id
    while let id = current, let entry = entries[id] {
      names.append(entry.item.name)
      current = entry.parent
    }
    return names.reversed()
  }

  /// All folders in depth-first order with their nesting depth, for "Move to…" menus.
  var allFolders: [(item: LibraryItem, depth: Int)] {
    var result: [(LibraryItem, Int)] = []
    func visit(_ items: [LibraryItem], depth: Int) {
      for item in items where item.isFolder {
        result.append((item, depth))
        visit(item.children ?? [], depth: depth + 1)
      }
    }
    visit(roots, depth: 0)
    return result
  }

  // MARK: Mutations

  /// Moves an item into a folder (or the root level for `nil`) at `index`, appending when `nil`.
  ///
  /// The index refers to the destination's children *before* the item is removed, which is how
  /// outline views report insertion points. Moving within the same parent is adjusted for that.
  func move(_ id: LibraryItem.ID, into folder: LibraryItem.ID?, at index: Int? = nil) throws {
    try validateMove(id, into: folder)
    let source = entries[id].map { (parent: $0.parent, index: $0.index) }
    guard let item = Self.remove(id, from: &roots) else { throw MoveError.itemNotFound }

    var insertionIndex = index
    if let index, let source, source.parent == folder, source.index < index {
      insertionIndex = index - 1
    }
    Self.insert(item, into: folder, at: insertionIndex, in: &roots)
  }

  /// Moves several items into a folder (or the root level for `nil`), keeping their order.
  ///
  /// `index` refers to the destination's children *after* the items were removed — what
  /// `OutlineDropProposal.insertionIndexAfterRemoval` provides. `nil` appends.
  func move(_ ids: [LibraryItem.ID], into folder: LibraryItem.ID?, at index: Int?) throws {
    for id in ids { try validateMove(id, into: folder) }
    let items = ids.compactMap { Self.remove($0, from: &roots) }
    for (offset, item) in items.enumerated() {
      Self.insert(item, into: folder, at: index.map { $0 + offset }, in: &roots)
    }
  }

  /// Inserts copies of several items into a folder (or the root level for `nil`), keeping their
  /// order. Copied folders bring copies of their contents; every copy gets a new identifier.
  ///
  /// `index` refers to the destination's children as they are — the originals stay in place.
  /// `nil` appends.
  func copy(_ ids: [LibraryItem.ID], into folder: LibraryItem.ID?, at index: Int?) throws {
    if let folder, item(folder)?.isFolder != true { throw MoveError.targetIsNotAFolder }
    let copies = try ids.map { id in
      guard let item = item(id) else { throw MoveError.itemNotFound }
      return item.copy()
    }
    for (offset, copy) in copies.enumerated() {
      Self.insert(copy, into: folder, at: index.map { $0 + offset }, in: &roots)
    }
  }

  // MARK: Drag and drop

  /// Decides whether and where a drag may be dropped — called on every pointer movement.
  func dropResult(
    for proposal: OutlineDropProposal<LibraryItem.ID>
  ) -> OutlineDropResult<LibraryItem.ID> {
    // Holding Option on macOS copies, as in the Finder.
    let operation: OutlineDropOperation = proposal.isCopyRequested ? .copy : .move
    // Moving a folder into itself or one of its subfolders would create a cycle. A copy would
    // not, but it would grow every time it is dropped again, so the demo rejects both.
    if proposal.isDroppingIntoOwnSubtree { return .reject }
    // Sections head the outline; they can be reordered, but never put inside anything.
    let movesSections = proposal.draggedIDs.contains { item($0)?.isSection == true }

    guard let parent = proposal.target.parent, let target = item(parent) else {
      return .accept(operation)
    }
    if target.isFolder { return movesSections ? .reject : .accept(operation) }

    // Documents cannot contain items: dropping onto one inserts right after it instead.
    guard let location = entries[parent] else { return .reject }
    if movesSections, location.parent != nil { return .reject }
    return .redirect(
      to: .insert(into: location.parent, at: location.index + 1), operation: operation)
  }

  /// Performs an accepted drop.
  func performDrop(
    _ proposal: OutlineDropProposal<LibraryItem.ID>, operation: OutlineDropOperation
  ) throws {
    switch operation {
    case .move:
      try move(
        proposal.draggedIDs, into: proposal.target.parent,
        at: proposal.insertionIndexAfterRemoval)
    case .copy:
      // The originals stay, so the index before removal is the right one.
      try copy(proposal.draggedIDs, into: proposal.target.parent, at: proposal.target.childIndex)
    }
  }

  /// Updates an accessory without changing the tree's identifiers or hierarchy.
  func setStatus(_ id: LibraryItem.ID, to status: LibraryItem.Status) {
    Self.update(id, in: &roots) { $0.status = status }
  }

  func rename(_ id: LibraryItem.ID, to name: String) {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    Self.update(id, in: &roots) { $0.name = trimmed }
  }

  /// Deletes an item with everything inside it — except a section, whose items move to the top
  /// level in its place.
  func delete(_ id: LibraryItem.ID) {
    if let index = roots.firstIndex(where: { $0.id == id }), roots[index].isSection {
      let section = roots.remove(at: index)
      roots.insert(contentsOf: section.children ?? [], at: index)
      return
    }
    _ = Self.remove(id, from: &roots)
  }

  /// Adds an item to a folder (or the root level for `nil`) and returns its identifier.
  @discardableResult
  func add(_ item: LibraryItem, into folder: LibraryItem.ID?) -> LibraryItem.ID {
    let target = folder.flatMap { self.item($0)?.isFolder == true ? $0 : nil }
    Self.insert(item, into: target, at: nil, in: &roots)
    return item.id
  }

  // MARK: Validation

  private func validateMove(_ id: LibraryItem.ID, into folder: LibraryItem.ID?) throws {
    guard let moved = item(id) else { throw MoveError.itemNotFound }
    // Menu actions mutate the model directly, so the host protects pinned sources there too.
    guard !isPinned(id) else { throw MoveError.itemIsPinned }
    guard let folder else { return }
    if moved.isSection { throw MoveError.sectionsStayAtTopLevel }
    guard let target = item(folder) else { throw MoveError.itemNotFound }
    guard target.isFolder else { throw MoveError.targetIsNotAFolder }
    if isAncestor(id, of: folder) { throw MoveError.wouldCreateCycle }
  }
}

// MARK: - Lookup

extension Library {
  /// An item with its place in the tree.
  struct Entry {
    let item: LibraryItem
    let parent: LibraryItem.ID?
    let index: Int
  }

  private var entries: [LibraryItem.ID: Entry] {
    // Read the tree every time, so views that ask for an item still follow its changes.
    let roots = roots
    if let lookup { return lookup }
    // Built without recursion, so deep chains need no deep call stack here.
    var built: [LibraryItem.ID: Entry] = [:]
    var pending: [(items: [LibraryItem], parent: LibraryItem.ID?)] = [(roots, nil)]
    while let (items, parent) = pending.popLast() {
      for (index, item) in items.enumerated() {
        built[item.id] = Entry(item: item, parent: parent, index: index)
        if let children = item.children, !children.isEmpty {
          pending.append((children, item.id))
        }
      }
    }
    lookup = built
    return built
  }

  /// Whether `ancestor` is `id` itself or contains it at any depth.
  private func isAncestor(_ ancestor: LibraryItem.ID, of id: LibraryItem.ID) -> Bool {
    var current: LibraryItem.ID? = id
    while let id = current {
      if id == ancestor { return true }
      current = entries[id]?.parent
    }
    return false
  }
}

// MARK: - Tree helpers

extension Library {

  fileprivate static func remove(_ id: LibraryItem.ID, from items: inout [LibraryItem])
    -> LibraryItem?
  {
    if let index = items.firstIndex(where: { $0.id == id }) {
      return items.remove(at: index)
    }
    for index in items.indices {
      guard var children = items[index].children,
        let removed = remove(id, from: &children)
      else { continue }
      items[index].children = children
      return removed
    }
    return nil
  }

  fileprivate static func insert(
    _ item: LibraryItem, into folder: LibraryItem.ID?, at index: Int?,
    in items: inout [LibraryItem]
  ) {
    guard let folder else {
      items.insert(item, at: clamped(index, count: items.count))
      return
    }
    update(folder, in: &items) { target in
      var children = target.children ?? []
      children.insert(item, at: clamped(index, count: children.count))
      target.children = children
    }
  }

  fileprivate static func update(
    _ id: LibraryItem.ID, in items: inout [LibraryItem], _ change: (inout LibraryItem) -> Void
  ) {
    for index in items.indices {
      if items[index].id == id {
        change(&items[index])
        return
      }
      if var children = items[index].children {
        update(id, in: &children, change)
        items[index].children = children
      }
    }
  }

  private static func clamped(_ index: Int?, count: Int) -> Int {
    guard let index else { return count }
    return min(max(index, 0), count)
  }
}

// MARK: - Sample data

extension Library {
  static var sample: [LibraryItem] {
    [
      .folder(
        "Work",
        [
          .folder(
            "Clients",
            [
              .folder(
                "Acme", [.document("Kickoff Notes"), .document("Proposal", status: .synced)]),
              .folder("Globex", [.document("Contract")]),
            ]),
          .folder("Internal", [.document("Roadmap"), .document("Retrospective")]),
          .document("Weekly Report", status: .new),
        ]),
      .folder(
        "Personal",
        [
          .folder("Travel", [.document("Packing List", status: .syncing), .document("Itinerary")]),
          .document("Recipes", status: .uploading),
        ]),
      .folder("Archive"),
      .document("Inbox", status: .unread),
      .document("Ideas", status: .warning),
    ]
  }
}
