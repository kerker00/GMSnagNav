import Testing

@testable import GMSnagNav

/// Checks the generated benchmark trees, so the benchmarks measure the shapes the plan
/// describes. These run in every test run; they use small sizes and finish quickly.
@Suite struct BenchmarkTreeTests {
  @Test(arguments: BenchmarkShape.allCases)
  func generatesTheRequestedNumberOfUniqueElements(shape: BenchmarkShape) {
    let model = BenchmarkTree(shape: shape, size: 1_000)
    let ids = model.preorder()
    #expect(model.count == 1_000)
    #expect(ids.count == 1_000)
    #expect(Set(ids).count == 1_000)
    #expect(OutlineTree(model.rootElements, children: model.childElements).count == 1_000)
  }

  @Test(arguments: BenchmarkShape.allCases)
  func generatesTheSameTreeEveryTime(shape: BenchmarkShape) {
    let first = BenchmarkTree(shape: shape, size: 2_000)
    let second = BenchmarkTree(shape: shape, size: 2_000)
    #expect(first.roots == second.roots)
    #expect(first.children == second.children)
  }

  @Test func wideKeepsEveryElementAtTheRootLevel() {
    let model = BenchmarkTree(shape: .wide, size: 1_000)
    #expect(model.roots.count == 1_000)
    #expect(model.children.isEmpty)
  }

  @Test func deepSplitsIntoChainsOfAtMostTheMaximumDepth() {
    let model = BenchmarkTree(shape: .deep, size: 25_000)
    #expect(model.roots.count == 3)
    #expect(model.maximumDepth() == BenchmarkTree.maximumDepth - 1)
    #expect(model.children.values.allSatisfy { $0.count == 1 })
  }

  @Test func balancedGivesEveryFullContainerTenChildren() {
    let model = BenchmarkTree(shape: .balanced, size: 1_000)
    #expect(model.roots.count == 10)
    // Only the container filled last may have fewer children.
    #expect(model.children.values.filter { $0.count != 10 }.count <= 1)
    #expect(model.maximumDepth() == 2)
  }

  @Test(arguments: [1_000, 10_000, 50_000])
  func foldersStayWithinFiveLevelsWithAThirdFoldersAboveTheLast(size: Int) {
    let model = BenchmarkTree(shape: .folders, size: size)
    let depths = model.depths()
    #expect(depths.values.max() ?? 0 <= 4)
    let upper = depths.filter { $0.value < 4 }.keys
    let share = Double(upper.filter { model.children[$0] != nil }.count) / Double(upper.count)
    #expect((0.25...0.42).contains(share))
    let filled = model.children.values.filter { !$0.isEmpty }
    let average = Double(filled.map(\.count).reduce(0, +)) / Double(filled.count)
    #expect((15...25).contains(average))
  }

  @Test func updatingValuesKeepsTheStructure() {
    let model = BenchmarkTree(shape: .folders, size: 1_000)
    let updated = model.updatingValues()
    let tree = OutlineTree(model.rootElements, children: model.childElements)
    let updatedTree = OutlineTree(updated.rootElements, children: updated.childElements)
    #expect(updatedTree.hasSameStructure(as: tree))
    #expect(updatedTree.changes(from: tree, loaded: Set(model.containers())).isEmpty)
    #expect(updatedTree.element(0)?.revision == 1)
  }

  @Test func reversesTheLongestSiblingList() {
    let wide = BenchmarkTree(shape: .wide, size: 2_000).reversingSiblings(upTo: 1_000)
    #expect(wide.reversed == 1_000)
    #expect(Array(wide.tree.roots.prefix(3)) == [999, 998, 997])
    #expect(wide.tree.roots[1_000] == 1_000)

    let balanced = BenchmarkTree(shape: .balanced, size: 1_000).reversingSiblings(upTo: 1_000)
    #expect(balanced.reversed == 10)
  }

  @Test(arguments: [BenchmarkShape.deep, .balanced, .folders])
  func movesASubtreeAndKeepsEveryElement(shape: BenchmarkShape) throws {
    let model = BenchmarkTree(shape: shape, size: 10_000)
    let moved = try #require(model.movingSubtree(closestTo: 1_000))
    #expect(moved.tree.preorder().count == 10_000)
    #expect(moved.tree.roots != model.roots)
    #expect(abs(moved.descendants - 1_000) < 1_000)
  }

  @Test func wideHasNoSubtreeToMove() {
    #expect(BenchmarkTree(shape: .wide, size: 1_000).movingSubtree(closestTo: 1_000) == nil)
  }

  @Test(arguments: BenchmarkShape.allCases)
  func insertsAndDeletesTheSameNumberOfElements(shape: BenchmarkShape) {
    let model = BenchmarkTree(shape: shape, size: 1_000)
    let changed = model.insertingAndDeleting(100)
    let before = Set(model.preorder())
    let after = Set(changed.preorder())
    #expect(changed.count == 1_000)
    #expect(after.count == 1_000)
    #expect(before.subtracting(after).count == 100)
    #expect(after.subtracting(before).count == 100)
  }
}
