import Testing

@testable import GMSnagNav

@Suite struct SearchResultsTests {
  let tree = OutlineTree(sampleRoots, children: \.children)

  @Test func treeSearchIncludesMatchesAndTheContainersAboveThem() {
    let result = tree.searchInclusion { $0.id == "a2x" || $0.id == "c" }
    #expect(result.matches == ["a2x", "c"])
    #expect(result.included == ["a", "a2", "a2x", "c"])
  }

  @Test func treeSearchWithoutMatchesIncludesNothing() {
    let result = tree.searchInclusion { _ in false }
    #expect(result.matches.isEmpty)
    #expect(result.included.isEmpty)
  }

  @Test func narrowedTreeKeepsOnlyIncludedElementsInOrder() {
    let narrowed = OutlineSearchTree(
      sampleRoots, children: \.children, full: tree, matching: { $0.id.hasPrefix("a2") })
    #expect(narrowed.tree.roots == ["a"])
    #expect(narrowed.tree.children(of: "a") == ["a2"])
    #expect(narrowed.tree.children(of: "a2") == ["a2x"])
    #expect(narrowed.firstMatch(selectable: { _ in true }) == "a2")
    #expect(narrowed.firstMatch(selectable: { $0 != "a2" }) == "a2x")
  }

  @Test func levelSearchFindsMatchesBelowTheContainerWithTheirOrigin() {
    let hits = tree.searchHits(below: "a", matching: { $0.id.contains("2") }, title: \.id)
    #expect(
      hits == [
        OutlineSearchHit(id: "a2", origin: []), OutlineSearchHit(id: "a2x", origin: ["a2"]),
      ])
  }

  @Test func rootLevelSearchCoversTheWholeTreeInDisplayOrder() {
    let hits = tree.searchHits(below: nil, matching: { _ in true }, title: \.id)
    #expect(hits.map(\.id) == ["a", "a1", "a2", "a2x", "b", "c"])
    #expect(hits.first { $0.id == "a2x" }?.origin == ["a", "a2"])
  }

  @Test func originJoinsContainersAndIsEmptyAtTheLevel() {
    #expect(OutlineSearch<TestItem>.originText([]) == nil)
    #expect(OutlineSearch<TestItem>.originText(["Notes", "Drafts"]) == "Notes › Drafts")
  }
}
