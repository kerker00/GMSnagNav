import SwiftUI
import Testing

@testable import GMSnagNav

/// Layer 1 of the 0.10 measurement plan: the package's own work, without views.
///
/// Opt-in: set `GMSNAGNAV_BENCHMARK` (see ``BenchmarkConfiguration``) and run a release build,
/// for example:
///
/// ```sh
/// GMSNAGNAV_BENCHMARK=all swift test -c release -Xswiftc -enable-testing \
///   --filter CoreBenchmarks
/// ```
@Suite(
  .serialized,
  .enabled(if: BenchmarkConfiguration.isEnabled, "Set GMSNAGNAV_BENCHMARK to run benchmarks"))
@MainActor struct CoreBenchmarks {
  @Test func coreBaseline() throws {
    let configuration = try #require(BenchmarkConfiguration.current)
    let run = BenchmarkRun(layer: "L1-core", configuration: configuration)
    for shape in configuration.shapes {
      for size in configuration.sizes {
        measure(shape: shape, size: size, in: run)
      }
    }
    try run.write(version: GMSnagNav.version)
  }

  /// The sizes the plan names for its operations.
  private enum Plan {
    static let siblingsToReverse = 1_000
    static let descendantsToMove = 1_000
    static let insertedAndDeleted = 100
    static let hoverProposals = 100
    static let manyDragged = 1_000
  }

  private func measure(shape: BenchmarkShape, size: Int, in run: BenchmarkRun) {
    let model = BenchmarkTree(shape: shape, size: size)
    #expect(model.count == size)
    let calls = HostCalls()
    let children = Self.children(of: model, calls: calls)
    let tree = OutlineTree(model.rootElements, children: children)
    let containers = model.containers()
    let everything = Set(containers)

    func record<Result>(
      _ operation: String, expansion: String = "any", note: String? = nil,
      _ body: () -> Result
    ) {
      run.measure(
        operation, shape: shape, size: size, expansion: expansion, calls: calls, note: note,
        body)
    }

    // Index the host tree, as every SwiftUI update does.
    record("index") { OutlineTree(model.rootElements, children: children) }

    // The whole body pass: index plus badges, pins, row sizing and hierarchy eligibility.
    let behavior = Self.behavior(for: model, children: children, calls: calls)
    record("body pass") {
      let tree = OutlineTree(model.rootElements, children: children)
      let resolved = behavior.resolvingBadges(in: tree).resolvingPinnedRows(in: tree)
        .resolvingRowSizingAndAccessories(in: tree).observingHierarchy(in: tree)
      return (tree, resolved)
    }

    if containers.isEmpty {
      run.skip("expand all", shape: shape, size: size, note: "no containers")
      run.skip("collapse all", shape: shape, size: size, note: "no containers")
    } else {
      record("expand all", note: "\(containers.count) containers") {
        (
          tree.expansionChanges(from: [], to: everything),
          tree.visibleRows(expanded: everything)
        )
      }
      record("collapse all", note: "\(containers.count) containers") {
        (tree.expansionChanges(from: everything, to: []), tree.visibleRows(expanded: []))
      }
    }

    let updated = model.updatingValues()
    let updatedTree = OutlineTree(updated.rootElements, children: Self.children(of: updated))
    let reversed = model.reversingSiblings(upTo: Plan.siblingsToReverse)
    let reversedTree = OutlineTree(
      reversed.tree.rootElements, children: Self.children(of: reversed.tree))
    let moved = model.movingSubtree(closestTo: Plan.descendantsToMove)
    let movedTree = moved.map {
      OutlineTree($0.tree.rootElements, children: Self.children(of: $0.tree))
    }
    let changed = model.insertingAndDeleting(Plan.insertedAndDeleted)
    let changedTree = OutlineTree(changed.rootElements, children: Self.children(of: changed))
    let pinned: (BenchmarkElement) -> Bool = {
      calls.record("isPinned")
      return Self.isPinned($0)
    }
    let handler = Self.dropHandler(calls: calls)
    let preorder = model.preorder()
    let actions = Self.actions(for: model, children: children, calls: calls)
    let source = preorder[preorder.count / 2]

    let states: [(name: String, expanded: Set<Int>)] =
      containers.isEmpty
      ? [("collapsed", [])] : [("collapsed", []), ("expanded", everything)]
    for (state, expanded) in states {
      let rows = tree.visibleRows(expanded: expanded)
      record("visible rows", expansion: state, note: "\(rows.count) rows") {
        tree.visibleRows(expanded: expanded)
      }

      // The diffs a renderer computes for host changes; `expanded` stands for the loaded items.
      record("update diff, same structure", expansion: state) {
        (updatedTree.hasSameStructure(as: tree), updatedTree.changes(from: tree, loaded: expanded))
      }
      record(
        "reverse siblings", expansion: state, note: "\(reversed.reversed) siblings reversed"
      ) {
        reversedTree.changes(from: tree, loaded: expanded)
      }
      if let moved, let movedTree {
        record(
          "move subtree", expansion: state, note: "\(moved.descendants) descendants moved"
        ) {
          movedTree.changes(from: tree, loaded: expanded)
        }
      } else {
        run.skip(
          "move subtree", shape: shape, size: size, expansion: state, note: "no containers")
      }
      record(
        "insert and delete", expansion: state,
        note: "\(Plan.insertedAndDeleted) inserted, \(Plan.insertedAndDeleted) deleted"
      ) {
        changedTree.changes(from: tree, loaded: expanded)
      }

      // Hovering during a drag: one resolution per proposed target, without the renderer cache.
      let targets = Self.hoverTargets(in: rows, count: Plan.hoverProposals)
      let manyDragged = min(Plan.manyDragged, size / 2)
      let draggedSets = [
        ("drop hover, 1 dragged", [source]),
        (
          "drop hover, \(manyDragged) dragged",
          stride(from: 0, to: preorder.count, by: preorder.count / manyDragged)
            .prefix(manyDragged).map { preorder[$0] }
        ),
      ]
      for (operation, dragged) in draggedSets {
        record(operation, expansion: state, note: "\(targets.count) targets") {
          targets.map { target in
            handler.resolve(
              draggedIDs: dragged, target: target, tree: tree, expanded: expanded,
              isPinned: pinned)
          }
        }
      }

      record("menus, move and copy", expansion: state, note: "\(containers.count) containers") {
        [OutlineDropOperation.move, .copy].map { operation in
          actions.destinationItems(
            for: [source], operation: operation, expanded: { expanded },
            title: { element in
              calls.record("title")
              return "Item \(element.id)"
            })
        }
      }
    }

    if containers.isEmpty {
      run.skip("expand one", shape: shape, size: size, note: "no containers")
    } else {
      // The root container with the most children, opened from the collapsed state.
      let largest = tree.roots.filter(tree.isExpandable).max {
        tree.children(of: $0).count < tree.children(of: $1).count
      }
      if let largest {
        record(
          "expand one", expansion: "collapsed",
          note: "\(tree.children(of: largest).count) children"
        ) {
          (
            tree.expansionChanges(from: [], to: [largest]),
            tree.visibleRows(expanded: [largest])
          )
        }
      }
    }
  }

  // MARK: Host closures

  private static func children(
    of model: BenchmarkTree, calls: HostCalls? = nil
  ) -> (BenchmarkElement) -> [BenchmarkElement]? {
    { element in
      calls?.record("children")
      return model.childElements(of: element)
    }
  }

  /// The first two elements are pinned, as a host's fixed entries would be.
  private static func isPinned(_ element: BenchmarkElement) -> Bool { element.id < 2 }

  private static func behavior(
    for model: BenchmarkTree, children: @escaping (BenchmarkElement) -> [BenchmarkElement]?,
    calls: HostCalls
  ) -> OutlineBehavior<BenchmarkElement> {
    SnagOutline(model.rootElements, children: children) { Text("Item \($0.id)") }
      .outlineBadge { element in
        calls.record("badge")
        return element.id % 7 == 0 ? .count(element.id % 100) : nil
      }
      .outlinePinned { element in
        calls.record("isPinned")
        return isPinned(element)
      }
      .outlineRowSizing(contentKey: { element in
        calls.record("contentKey")
        return element.revision
      }) { element in
        calls.record("rowSizing")
        return element.id % 10 == 0 ? .content(minimumHeight: 28) : .native
      }
      .outlineHierarchyMovable { _ in
        calls.record("canMoveHierarchy")
        return true
      }
      .behavior
  }

  private static func dropHandler(calls: HostCalls) -> OutlineDropHandler<Int> {
    OutlineDropHandler(
      validate: { proposal in
        calls.record("validate")
        return proposal.isDroppingIntoOwnSubtree ? .reject : .accept(.move)
      },
      perform: { _, _ in true })
  }

  private static func actions(
    for model: BenchmarkTree, children: @escaping (BenchmarkElement) -> [BenchmarkElement]?,
    calls: HostCalls
  ) -> OutlineActions<BenchmarkElement> {
    OutlineActions(
      data: { model.rootElements }, children: children,
      isPinned: { element in
        calls.record("isPinned")
        return isPinned(element)
      },
      validate: { proposal in
        calls.record("validate")
        return proposal.isDroppingIntoOwnSubtree
          ? .reject : .accept(proposal.isCopyRequested ? .copy : .move)
      },
      perform: { _, _ in true })
  }

  /// Targets spread evenly over the visible rows: onto containers, between other rows.
  private static func hoverTargets(
    in rows: [VisibleRow<Int>], count: Int
  ) -> [OutlineDropTarget<Int>] {
    let step = max(1, rows.count / count)
    return stride(from: 0, to: rows.count, by: step).prefix(count).map { index in
      let row = rows[index]
      return row.isExpandable ? .onto(row.id) : .insert(into: row.parent, at: row.index)
    }
  }
}
