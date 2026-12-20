#if os(macOS)
  import Foundation
  import SwiftUI
  import Testing

  @testable import GMSnagNav

  /// Runs of removals and insertions in one parent reach AppKit as one call each.
  @MainActor
  @Suite struct BatchedChangesTests {
    typealias Coordinator = OutlineCoordinator<TestItem, Text>

    @Test func combinesRemovalsFromTheBackOfOneParent() {
      let batched = Coordinator.batched([
        .remove(parent: "a", index: 5), .remove(parent: "a", index: 2),
        .remove(parent: nil, index: 1), .remove(parent: "a", index: 0),
      ])
      #expect(
        batched == [
          .remove(parent: "a", indices: [2, 5]), .remove(parent: nil, indices: [1]),
          .remove(parent: "a", indices: [0]),
        ])
    }

    @Test func combinesInsertionsFromTheFrontOfOneParent() {
      let batched = Coordinator.batched([
        .insert(id: "x", parent: nil, index: 1), .insert(id: "y", parent: nil, index: 3),
        .insert(id: "z", parent: nil, index: 2),
      ])
      #expect(
        batched == [.insert(parent: nil, indices: [1, 3]), .insert(parent: nil, indices: [2])])
    }

    @Test func keepsMovesAndReloadsApart() {
      let batched = Coordinator.batched([
        .insert(id: "x", parent: nil, index: 0),
        .move(id: "m", fromParent: nil, fromIndex: 4, toParent: nil, toIndex: 1),
        .insert(id: "y", parent: nil, index: 2), .reload("b"),
      ])
      #expect(
        batched == [
          .insert(parent: nil, indices: [0]),
          .move(id: "m", fromParent: nil, fromIndex: 4, toParent: nil, toIndex: 1),
          .insert(parent: nil, indices: [2]), .reload("b"),
        ])
    }

    /// A reversed level has far more moves than the renderer animates; the diff stops early.
    @Test func diffGivesUpAboveTheLimit() {
      let roots = (0..<1_000).map { TestItem.leaf("\($0)") }
      let old = OutlineTree(roots, children: \.children)
      let new = OutlineTree(roots.reversed(), children: \.children)
      #expect(new.changes(from: old, loaded: [], limit: 250) == nil)
      let all = new.changes(from: old, loaded: [])
      #expect(all.count > 250)
      #expect(new.changes(from: old, loaded: [], limit: all.count) == all)
    }
  }
#endif
