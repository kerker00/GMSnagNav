import SwiftUI

extension SnagOutline {
  /// Lets the user drag elements to move them within the outline.
  ///
  /// Dragging is off by default. Dragged elements travel as in-process references, so element
  /// identifiers do not have to be `Codable`; drops from other apps or other outlines are not
  /// accepted. Handle drops with ``onOutlineDrop(validate:perform:)``.
  ///
  /// Apply this modifier directly to the `SnagOutline`, before any other view modifier.
  ///
  /// - Parameter canDrag: Returns whether an element can be dragged. When several rows are
  ///   dragged together, only the draggable ones are included.
  public func outlineDraggable(_ canDrag: @escaping (Element) -> Bool = { _ in true }) -> Self {
    var copy = self
    copy.behavior.canDrag = canDrag
    return copy
  }

  /// Handles elements dropped onto the outline.
  ///
  /// While the user drags, `validate` is called repeatedly with the current ``OutlineDropProposal``
  /// and decides whether the drop is allowed, and where: return ``OutlineDropResult/reject`` to
  /// refuse it, ``OutlineDropResult/accept(_:)`` to allow it, or
  /// ``OutlineDropResult/redirect(to:operation:)`` to show and perform it somewhere else. Accept
  /// with ``OutlineDropOperation/copy`` when ``OutlineDropProposal/isCopyRequested`` is set to let
  /// the user copy elements by holding the Option key on macOS. When the
  /// user releases the mouse or finger, `perform` receives the final proposal — with a redirected
  /// target already applied — and the accepted operation, and changes the host's data.
  ///
  /// GMSnagNav never changes the data itself. After `perform` updates the model, the outline
  /// animates the rows to their new place.
  ///
  /// Both callbacks receive normalized ``OutlineDropProposal/draggedIDs``: only top-level elements
  /// in display order, so a descendant dragged together with its ancestor is not moved twice.
  ///
  /// ```swift
  /// .outlineDraggable()
  /// .onOutlineDrop { proposal in
  ///   proposal.isDroppingIntoOwnSubtree ? .reject : .accept(.move)
  /// } perform: { proposal, _ in
  ///   library.move(proposal.draggedIDs, into: proposal.target.parent,
  ///                at: proposal.insertionIndexAfterRemoval)
  /// }
  /// ```
  ///
  /// Apply this modifier directly to the `SnagOutline`, before any other view modifier.
  ///
  /// - Parameters:
  ///   - validate: Decides whether and where a proposed drop is allowed. Keep it fast and free of
  ///     side effects; it runs while the pointer moves. Its answer for a position is reused until
  ///     the data or the expansion changes or the drag ends. By default, drops into a dragged element's own subtree are
  ///     rejected and everything else is accepted as a move.
  ///   - perform: Changes the host's data for an accepted drop and returns whether it succeeded.
  public func onOutlineDrop(
    validate: @escaping (OutlineDropProposal<ID>) -> OutlineDropResult<ID> = { proposal in
      proposal.isDroppingIntoOwnSubtree ? .reject : .accept(.move)
    },
    perform: @escaping (OutlineDropProposal<ID>, OutlineDropOperation) -> Bool
  ) -> Self {
    var copy = self
    copy.behavior.drop = OutlineDropHandler(validate: validate, perform: perform)
    copy.behavior.actionTree = nil
    return copy
  }

  /// Reports when the user starts and stops dragging rows of the outline.
  ///
  /// `handler` receives ``OutlineDragEvent/began(ids:)`` when a drag of rows starts, and
  /// ``OutlineDragEvent/ended(ids:outcome:)`` exactly once when it ends, with what happened to it:
  /// performed in the outline, rejected there, or not dropped. Use it to dim the dragged
  /// elements, pause work that would change them, or update a status line.
  ///
  /// ```swift
  /// .outlineDraggable()
  /// .onOutlineDrag { event in
  ///   switch event {
  ///   case .began(let ids): library.markMoving(ids)
  ///   case .ended(let ids, _): library.clearMoving(ids)
  ///   }
  /// }
  /// ```
  ///
  /// A long press that only opens a row's context menu is no drag. Only drags of rows from this
  /// outline are reported, also when they end over another view or another app; drags from
  /// elsewhere over the outline are not. In a compact width with
  /// ``outlineDrillDown(path:level:)``, a drag that passes through several levels is one drag.
  /// When the outline goes away during a drag, the drag ends as
  /// ``OutlineDragOutcome/notDropped``, reported just after the update that removed it.
  ///
  /// Apply this modifier directly to the `SnagOutline`, before any other view modifier.
  ///
  /// - Parameter handler: Receives the start and the end of every drag of rows.
  public func onOutlineDrag(_ handler: @escaping (OutlineDragEvent<ID>) -> Void) -> Self {
    var copy = self
    copy.behavior.dragEvents = handler
    return copy
  }
}

/// The host's drop callbacks.
struct OutlineDropHandler<ID: Hashable & Sendable> {
  let validate: (OutlineDropProposal<ID>) -> OutlineDropResult<ID>
  let perform: (OutlineDropProposal<ID>, OutlineDropOperation) -> Bool
}

extension OutlineDropHandler {
  /// Asks the host whether and where dragged elements may be dropped at a proposed target.
  ///
  /// Shared by both renderers, so validation and redirects behave the same on every platform.
  ///
  /// - Returns: The proposal — with a redirected target if the host asked for one — and the
  ///   accepted operation, or `nil` if the drop is not allowed.
  func resolve<Element: Identifiable>(
    draggedIDs: [ID], target: OutlineDropTarget<ID>, tree: OutlineTree<Element>,
    expanded: Set<ID>, isCopyRequested: Bool = false, isPinned: ((Element) -> Bool)? = nil
  ) -> (proposal: OutlineDropProposal<ID>, operation: OutlineDropOperation)?
  where Element.ID == ID {
    // A target proposed before the host's data changed may no longer exist.
    guard tree.isValidDropTarget(target) else { return nil }
    return resolve(
      sources: dragSources(draggedIDs, tree: tree, isPinned: isPinned), target: target,
      tree: tree, expanded: expanded, isCopyRequested: isCopyRequested, isPinned: isPinned)
  }

  /// The elements a drag of `draggedIDs` carries: the known ones that are not pinned, without
  /// those inside another dragged element, in display order. They stay the same for a drag
  /// while the snapshot does, so renderers compute them once per drag and snapshot.
  func dragSources<Element: Identifiable>(
    _ draggedIDs: [ID], tree: OutlineTree<Element>, isPinned: ((Element) -> Bool)?
  ) -> [ID] where Element.ID == ID {
    let unpinned = draggedIDs.filter { id in
      guard let element = tree.element(id) else { return false }
      return isPinned?(element) != true
    }
    return tree.normalizedSources(unpinned)
  }

  /// Resolves a drop of `sources`, which ``dragSources(_:tree:isPinned:)`` returned for the same
  /// snapshot.
  func resolve<Element: Identifiable>(
    sources: [ID], target: OutlineDropTarget<ID>, tree: OutlineTree<Element>,
    expanded: Set<ID>, isCopyRequested: Bool = false, isPinned: ((Element) -> Bool)? = nil,
    lastPinnedIndex: ((ID?) -> Int?)? = nil
  ) -> (proposal: OutlineDropProposal<ID>, operation: OutlineDropOperation)?
  where Element.ID == ID {
    guard tree.isValidDropTarget(target) else { return nil }
    return resolve(
      target: target, tree: tree, isPinned: isPinned, lastPinnedIndex: lastPinnedIndex
    ) { target in
      OutlineDropProposal(
        sources: sources, target: target, tree: tree, expanded: expanded,
        isCopyRequested: isCopyRequested)
    }
  }

  /// Shares validation and pin-adjusted redirects with prepared explicit menu proposals.
  func resolve<Element: Identifiable>(
    target: OutlineDropTarget<ID>, tree: OutlineTree<Element>,
    isPinned: ((Element) -> Bool)?, lastPinnedIndex: ((ID?) -> Int?)? = nil,
    proposal makeProposal: (OutlineDropTarget<ID>) -> OutlineDropProposal<ID>
  ) -> (proposal: OutlineDropProposal<ID>, operation: OutlineDropOperation)?
  where Element.ID == ID {
    guard tree.isValidDropTarget(target) else { return nil }
    let target = tree.targetAfterPinnedRows(
      target, isPinned: isPinned, lastPinnedIndex: lastPinnedIndex)
    let proposal = makeProposal(target)
    guard !proposal.draggedIDs.isEmpty else { return nil }

    switch validate(proposal) {
    case .reject:
      return nil
    case .accept(let operation):
      return (proposal, operation)
    case .redirect(let redirected, let operation):
      guard tree.isValidDropTarget(redirected) else { return nil }
      let adjusted = tree.targetAfterPinnedRows(
        redirected, isPinned: isPinned, lastPinnedIndex: lastPinnedIndex)
      let proposal = makeProposal(adjusted)
      if adjusted != redirected {
        // A redirect is permission for its exact target. Ask again when pinning changes it;
        // conflicting redirects must not silently bypass either the host or the pinned span.
        switch validate(proposal) {
        case .accept(let operation): return (proposal, operation)
        case .redirect(let target, let operation) where target == adjusted:
          return (proposal, operation)
        default: return nil
        }
      }
      return (proposal, operation)
    }
  }
}

/// Remembers the host's answers during a drag, so moving over the same position again does not
/// ask the host again.
///
/// Renderers clear it whenever the host provides a new snapshot or expansion, since either can
/// change the answer, and when the drag ends.
struct DropResolutionCache<ID: Hashable & Sendable> {
  typealias Resolution = (proposal: OutlineDropProposal<ID>, operation: OutlineDropOperation)

  private struct Key: Hashable {
    let draggedIDs: [ID]
    let target: OutlineDropTarget<ID>
    let isCopyRequested: Bool
  }

  private var resolutions: [Key: Resolution?] = [:]
  private var sources: [[ID]: [ID]] = [:]
  /// The pinned span of each parent the drag hovered over. A reference, so resolving a drop can
  /// fill it while the cache itself is being accessed.
  private(set) var pinnedSpans = PinnedSpans<ID>()

  /// Returns the remembered sources of a drag of `draggedIDs`, or makes and remembers them.
  mutating func sources(for draggedIDs: [ID], make: () -> [ID]) -> [ID] {
    if let cached = sources[draggedIDs] { return cached }
    let made = make()
    sources[draggedIDs] = made
    return made
  }

  /// Returns the remembered resolution for dragging `draggedIDs` to `target`, or resolves and
  /// remembers it; `nil` stands for a rejected drop.
  mutating func resolution(
    for draggedIDs: [ID], target: OutlineDropTarget<ID>, isCopyRequested: Bool = false,
    resolve: () -> Resolution?
  ) -> Resolution? {
    let key = Key(draggedIDs: draggedIDs, target: target, isCopyRequested: isCopyRequested)
    if let cached = resolutions[key] { return cached }
    let resolution = resolve()
    resolutions[key] = .some(resolution)
    return resolution
  }

  /// Resolves a drop of `draggedIDs` at `target` with the host's handler, reusing the sources
  /// and answers remembered for this drag. `expanded` is read only when the host is asked.
  ///
  /// Renderers call this instead of combining the cache and the handler themselves: on their
  /// main-actor coordinators the Swift 6.2 compiler crashes in its sendability analysis on that
  /// combination of closures.
  mutating func resolve<Element: Identifiable>(
    _ draggedIDs: [ID], target: OutlineDropTarget<ID>, isCopyRequested: Bool = false,
    with drop: OutlineDropHandler<ID>, tree: OutlineTree<Element>,
    expanded: @autoclosure () -> Set<ID>, isPinned: ((Element) -> Bool)?
  ) -> Resolution? where Element.ID == ID {
    let sources = sources(for: draggedIDs) {
      drop.dragSources(draggedIDs, tree: tree, isPinned: isPinned)
    }
    let lastPinnedIndex = pinnedSpans.lastPinnedIndex(in: tree, isPinned: isPinned)
    return resolution(for: draggedIDs, target: target, isCopyRequested: isCopyRequested) {
      let signpost = outlineSignposter.beginInterval(
        "Drop resolution", id: outlineSignposter.makeSignpostID(), "\(draggedIDs.count) dragged")
      defer { outlineSignposter.endInterval("Drop resolution", signpost) }
      return drop.resolve(
        sources: sources, target: target, tree: tree, expanded: expanded(),
        isCopyRequested: isCopyRequested, isPinned: isPinned, lastPinnedIndex: lastPinnedIndex)
    }
  }

  /// Forgets all remembered resolutions.
  mutating func removeAll() {
    resolutions.removeAll()
    sources.removeAll()
    pinnedSpans = PinnedSpans()
  }
}

extension OutlineTree where ID: Sendable {
  /// Whether a drop target refers to an existing parent and an index within its children.
  func isValidDropTarget(_ target: OutlineDropTarget<ID>) -> Bool {
    if let parent = target.parent, !contains(parent) { return false }
    guard let childIndex = target.childIndex else { return true }
    return (0...children(of: target.parent).count).contains(childIndex)
  }
}
