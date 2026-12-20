/// A match of an outline search in a drill-down level: the element and the titles of the
/// containers between the level and the match, outermost first.
struct OutlineSearchHit<ID: Hashable>: Hashable {
  let id: ID
  let origin: [String]
}

extension OutlineTree {
  /// The elements a search shows in a tree: those that match and every container above them.
  ///
  /// - Returns: The matching elements, and those together with their ancestors.
  func searchInclusion(matching matches: (Element) -> Bool) -> (
    matches: Set<ID>, included: Set<ID>
  ) {
    var matched: Set<ID> = []
    var included: Set<ID> = []
    var pending = Array(roots.reversed())
    while let id = pending.popLast() {
      guard let node = node(id) else { continue }
      if matches(node.element) {
        matched.insert(id)
        // Ancestors already included stop the walk up: theirs are included too.
        var current: ID? = id
        while let element = current, included.insert(element).inserted {
          current = parent(of: element)
        }
      }
      pending.append(contentsOf: (node.children ?? []).reversed())
    }
    return (matched, included)
  }

  /// The matches below `container`, or in the whole tree for `nil`, in display order.
  ///
  /// - Parameters:
  ///   - container: The level whose subtree is searched; the container itself is not a match.
  ///   - matches: Whether an element matches the search.
  ///   - title: The name of a container, for the origin of the matches inside it.
  func searchHits(
    below container: ID?, matching matches: (Element) -> Bool, title: (Element) -> String
  ) -> [OutlineSearchHit<ID>] {
    var hits: [OutlineSearchHit<ID>] = []
    var pending = children(of: container).reversed().map { (id: $0, origin: [String]()) }
    while let (id, origin) = pending.popLast() {
      guard let node = node(id) else { continue }
      if matches(node.element) { hits.append(OutlineSearchHit(id: id, origin: origin)) }
      guard let children = node.children, !children.isEmpty else { continue }
      let inner = origin + [title(node.element)]
      pending.append(contentsOf: children.reversed().map { (id: $0, origin: inner) })
    }
    return hits
  }
}
