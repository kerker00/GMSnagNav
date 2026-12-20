import SwiftUI

extension SnagOutline {
  /// Keeps designated rows at the beginning of their sibling list.
  ///
  /// Pinned elements cannot be dragged or reordered with the keyboard or VoiceOver. Insertions
  /// before or between pinned siblings move behind the last pinned sibling, including copies.
  /// The host validates the adjusted proposal and receives its final insertion index.
  ///
  /// Put pinned elements first in your data: this modifier never sorts or changes your model.
  /// Pinning is relative to siblings, not the scroll position; a pinned row scrolls normally,
  /// and moving its ancestor carries it along with the rest of that subtree.
  /// Selection, expansion, renaming, deletion and drops onto containers keep their usual rules.
  /// Protect model changes made outside the outline in your own code.
  ///
  /// Apply this modifier directly to the `SnagOutline`, before any other view modifier.
  ///
  /// - Parameter isPinned: Whether an element has a fixed position among its siblings.
  public func outlinePinned(_ isPinned: @escaping (Element) -> Bool) -> Self {
    var copy = self
    copy.behavior.isPinned = isPinned
    return copy
  }
}

extension OutlineBehavior {
  /// Asks whether an element is pinned once, when a row needs it, and remembers it in `values`.
  ///
  /// Visible rows read their pins again in their bodies, where SwiftUI tracks the host state
  /// they depend on; drops and actions read `liveIsPinned`.
  func resolvingPinnedRows(values: OutlineRowValues<Element.ID> = .init()) -> Self {
    guard let isPinned = liveIsPinned ?? isPinned else { return self }
    var copy = self
    copy.liveIsPinned = isPinned
    copy.isPinned = { element in values.value(\.pins, of: element.id) { isPinned(element) } }
    return copy
  }
}

extension OutlineTree where ID: Sendable {
  /// Reserves the span through the last pinned sibling, even if the host interleaves normal rows.
  ///
  /// `lastPinnedIndex`, when given, returns the index of the last pinned child of a parent, as
  /// `PinnedSpans` remembers it for a drag; a drag then does not scan the siblings at every
  /// position.
  func targetAfterPinnedRows(
    _ target: OutlineDropTarget<ID>, isPinned: ((Element) -> Bool)?,
    lastPinnedIndex: ((ID?) -> Int?)? = nil
  ) -> OutlineDropTarget<ID> {
    guard let isPinned, let index = target.childIndex else { return target }
    let lastPinned: Int? =
      lastPinnedIndex.map { $0(target.parent) }
      ?? self.lastPinnedIndex(in: target.parent, isPinned: isPinned)
    guard let lastPinned, index <= lastPinned else { return target }
    return .insert(into: target.parent, at: lastPinned + 1)
  }

  /// The index of the last pinned child of `parent`, or of the root level for `nil`.
  func lastPinnedIndex(in parent: ID?, isPinned: (Element) -> Bool) -> Int? {
    children(of: parent).lastIndex { id in element(id).map(isPinned) == true }
  }
}

/// The last pinned child of each parent a drag hovered over, found once per drag and snapshot.
final class PinnedSpans<ID: Hashable> {
  private var lastPinnedIndices: [ID?: Int?] = [:]

  /// Returns the remembered index for `parent`, or finds and remembers it.
  func lastPinnedIndex(in parent: ID?, find: () -> Int?) -> Int? {
    if let index = lastPinnedIndices[parent] { return index }
    let index = find()
    lastPinnedIndices[parent] = .some(index)
    return index
  }

  /// Finds the last pinned child of a parent in `tree`, remembered here; `nil` without pins.
  func lastPinnedIndex<Element: Identifiable>(
    in tree: OutlineTree<Element>, isPinned: ((Element) -> Bool)?
  ) -> ((ID?) -> Int?)? where Element.ID == ID, ID: Sendable {
    guard let isPinned else { return nil }
    return { parent in
      self.lastPinnedIndex(in: parent) { tree.lastPinnedIndex(in: parent, isPinned: isPinned) }
    }
  }
}
