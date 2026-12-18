import Testing

@testable import GMSnagNav

@Suite struct DrillDownPathTests {
  let tree = OutlineTree(sampleRoots, children: \.children)

  @Test func keepsAChainOfContainersFromTheRoot() {
    #expect(tree.validDrillDownPath([]) == [])
    #expect(tree.validDrillDownPath(["a"]) == ["a"])
    #expect(tree.validDrillDownPath(["a", "a2"]) == ["a", "a2"])
    // An empty container opens as an empty level.
    #expect(tree.validDrillDownPath(["b"]) == ["b"])
  }

  @Test func endsAtTheFirstIdentifierThatCannotBeShown() {
    // Unknown identifiers and leaves end the path.
    #expect(tree.validDrillDownPath(["a", "gone", "a2"]) == ["a"])
    #expect(tree.validDrillDownPath(["a", "a1"]) == ["a"])
    #expect(tree.validDrillDownPath(["c"]) == [])
    // Containers must sit directly below the one before them.
    #expect(tree.validDrillDownPath(["a2"]) == [])
    #expect(tree.validDrillDownPath(["b", "a2"]) == ["b"])
  }

  @Test func followsDataChanges() {
    // a2 moved to the root level: the old path ends before it, the new one is valid.
    let roots: [TestItem] = [
      .group("a", [.leaf("a1")]), .group("a2", [.leaf("a2x")]), .group("b"), .leaf("c"),
    ]
    let moved = OutlineTree(roots, children: \.children)
    #expect(moved.validDrillDownPath(["a", "a2"]) == ["a"])
    #expect(moved.validDrillDownPath(["a2"]) == ["a2"])
  }

  @Test func opensTheLevelsAboveAnElement() {
    #expect(tree.drillDownPath(toShow: "a") == [])
    #expect(tree.drillDownPath(toShow: "a1") == ["a"])
    #expect(tree.drillDownPath(toShow: "a2") == ["a"])
    #expect(tree.drillDownPath(toShow: "a2x") == ["a", "a2"])
    #expect(tree.drillDownPath(toShow: "gone") == nil)
  }

  @Test func listsOneLevelFlat() throws {
    let roots = tree.levelRows(of: nil)
    #expect(roots.map(\.id) == ["a", "b", "c"])
    #expect(roots.allSatisfy { $0.depth == 0 && $0.parent == nil && !$0.isExpanded })
    #expect(roots.map(\.isExpandable) == [true, true, false])
    #expect(roots.map(\.index) == [0, 1, 2])

    let level = tree.levelRows(of: "a")
    #expect(level.map(\.id) == ["a1", "a2"])
    #expect(level.allSatisfy { $0.depth == 0 && $0.parent == "a" && !$0.isExpanded })
    let a2 = try #require(level.last)
    #expect(a2.isExpandable && a2.childCount == 1)

    #expect(tree.levelRows(of: "b").isEmpty)
  }
}
