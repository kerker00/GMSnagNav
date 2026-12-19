import Testing

@testable import GMSnagNav

@Suite struct ExpansionChangesTests {
  let tree = OutlineTree(sampleRoots, children: \.children)

  @Test func computesIndexPaths() {
    #expect(tree.indexPath(of: "a") == [0])
    #expect(tree.indexPath(of: "a2") == [0, 1])
    #expect(tree.indexPath(of: "a2x") == [0, 1, 0])
    #expect(tree.indexPath(of: "c") == [2])
    #expect(tree.indexPath(of: "missing").isEmpty)
  }

  @Test func reportsNoChangesForEqualStates() {
    let changes = tree.expansionChanges(from: ["a", "a2"], to: ["a2", "a"])
    #expect(changes.isEmpty)
  }

  @Test func expandsTopDownInDisplayOrder() {
    let changes = tree.expansionChanges(from: [], to: ["b", "a2", "a"])
    #expect(changes.expand == ["a", "a2", "b"])
    #expect(changes.collapse.isEmpty)
  }

  @Test func collapsesDeepestFirst() {
    let changes = tree.expansionChanges(from: ["a", "a2", "b"], to: [])
    #expect(changes.collapse == ["a2", "a", "b"])
    #expect(changes.expand.isEmpty)
  }

  @Test func combinesCollapsingAndExpanding() {
    let changes = tree.expansionChanges(from: ["a", "a2"], to: ["a", "b"])
    #expect(changes.collapse == ["a2"])
    #expect(changes.expand == ["b"])
  }

  @Test func keepsExpansionOfChildrenIndependentOfTheirParent() {
    // Collapsing a must not implicitly collapse a2; its state survives for the next expand.
    let changes = tree.expansionChanges(from: ["a", "a2"], to: ["a2"])
    #expect(changes.collapse == ["a"])
    #expect(changes.expand.isEmpty)
  }

  @Test func ignoresLeavesAndUnknownIdentifiers() {
    let changes = tree.expansionChanges(from: ["removed"], to: ["c", "a1", "missing", "a"])
    #expect(changes.expand == ["a"])
    #expect(changes.collapse.isEmpty)
  }

  @Test func ordersManyChangesLikeTheirIndexPaths() {
    // Above 32 changes the order comes from one walk of the tree instead of index paths.
    let roots = (0..<20).map { root in
      TestItem.group(
        "r\(root)", [.group("r\(root)a", [.group("r\(root)ax")]), .group("r\(root)b")])
    }
    let tree = OutlineTree(roots, children: \.children)
    let all = Set(
      roots.flatMap { root in
        [root.id, "\(root.id)a", "\(root.id)ax", "\(root.id)b"]
      })
    let byPath = { (ids: Set<String>) in
      ids.sorted { tree.indexPath(of: $0).lexicographicallyPrecedes(tree.indexPath(of: $1)) }
    }

    let expanding = tree.expansionChanges(from: [], to: all)
    #expect(expanding.expand == byPath(all))

    let collapsing = tree.expansionChanges(from: all, to: [])
    let deepestFirst = byPath(all).enumerated().sorted { lhs, rhs in
      let left = tree.indexPath(of: lhs.element).count
      let right = tree.indexPath(of: rhs.element).count
      return left != right ? left > right : lhs.offset < rhs.offset
    }.map(\.element)
    #expect(collapsing.collapse == deepestFirst)
  }

  /// One element per level of a chain; built by a closure, not as nested values, whose
  /// destruction would nest one call per level.
  struct Link: Identifiable {
    let id: Int
  }

  @Test func ordersTheChangesOfADeepChain() {
    let depth = 10_000
    let tree = OutlineTree(
      [Link(id: 0)], children: { $0.id < depth - 1 ? [Link(id: $0.id + 1)] : nil })
    // The last link is a leaf, so it never shows up as a change.
    let all = Set(0..<depth)
    let folders = 0..<(depth - 1)
    #expect(tree.expansionChanges(from: [], to: all).expand == Array(folders))
    #expect(tree.expansionChanges(from: all, to: []).collapse == folders.reversed())
  }

  @Test func findsCollapsedAncestorsToReveal() {
    #expect(tree.ancestorsToReveal("a2x", expanded: []) == ["a", "a2"])
    #expect(tree.ancestorsToReveal("a2x", expanded: ["a"]) == ["a2"])
    #expect(tree.ancestorsToReveal("a2x", expanded: ["a", "a2"]).isEmpty)
    #expect(tree.ancestorsToReveal("c", expanded: []).isEmpty)
    #expect(tree.ancestorsToReveal("missing", expanded: []).isEmpty)
  }
}
