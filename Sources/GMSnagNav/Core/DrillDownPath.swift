extension OutlineTree {
  /// The longest prefix of `path` that is still a chain of containers from the root level down.
  ///
  /// A drill-down path names the containers whose levels are open, outermost first. When the
  /// data changes, a container may disappear, become a leaf or move elsewhere; the levels from
  /// there on can no longer be shown, so only the part before it remains valid.
  func validDrillDownPath(_ path: [ID]) -> [ID] {
    var result: [ID] = []
    var parent: ID?
    for id in path {
      guard let node = node(id), node.parent == parent, node.children != nil else { break }
      result.append(id)
      parent = id
    }
    return result
  }

  /// The containers to open, outermost first, so that the level showing `id` is on top; `nil`
  /// for unknown identifiers.
  ///
  /// A root element is shown by the root level, so its path is empty.
  func drillDownPath(toShow id: ID) -> [ID]? {
    guard contains(id) else { return nil }
    return ancestors(of: id).reversed()
  }

  /// The rows of one drill-down level: the children of `container`, or the root elements for
  /// `nil`, each without indentation and never expanded.
  func levelRows(of container: ID?) -> [VisibleRow<ID>] {
    children(of: container).enumerated().compactMap { index, id in
      guard let node = node(id) else { return nil }
      return VisibleRow(
        id: id, depth: 0, parent: container, index: index, isExpandable: node.children != nil,
        isExpanded: false, childCount: node.children?.count ?? 0)
    }
  }
}
