import SwiftUI

@testable import GMSnagNav

/// The host side of the benchmarks: closures as an app would pass them, each counting its calls.
@MainActor
enum BenchmarkClosures {
  static func children(
    of model: BenchmarkTree, calls: HostCalls? = nil
  ) -> (BenchmarkElement) -> [BenchmarkElement]? {
    { element in
      calls?.record("children")
      return model.childElements(of: element)
    }
  }

  /// The first two elements are pinned, as a host's fixed entries would be.
  static func isPinned(_ element: BenchmarkElement) -> Bool { element.id < 2 }

  static func validate(calls: HostCalls) -> (OutlineDropProposal<Int>) -> OutlineDropResult<Int> {
    { proposal in
      calls.record("validate")
      return proposal.isDroppingIntoOwnSubtree
        ? .reject : .accept(proposal.isCopyRequested ? .copy : .move)
    }
  }

  static func dropHandler(calls: HostCalls) -> OutlineDropHandler<Int> {
    OutlineDropHandler(validate: validate(calls: calls), perform: { _, _ in true })
  }

  /// A behavior with badges, pins, row sizing, hierarchy movement, dragging and drops.
  static func behavior(calls: HostCalls) -> OutlineBehavior<BenchmarkElement> {
    SnagOutline([BenchmarkElement](), children: { _ in nil }) { Text("Item \($0.id)") }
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
      .outlineDraggable { _ in
        calls.record("canDrag")
        return true
      }
      .onOutlineDrop(validate: validate(calls: calls), perform: { _, _ in true })
      .behavior
  }

  /// What `SnagOutline.body` does with every update before handing the tree to a renderer.
  static func bodyPass(
    roots: [BenchmarkElement], children: (BenchmarkElement) -> [BenchmarkElement]?,
    behavior: OutlineBehavior<BenchmarkElement>
  ) -> (tree: OutlineTree<BenchmarkElement>, behavior: OutlineBehavior<BenchmarkElement>) {
    let tree = OutlineTree(roots, children: children)
    let resolved = behavior.resolvingBadges(in: tree).resolvingPinnedRows(in: tree)
      .resolvingRowSizingAndAccessories(in: tree).observingHierarchy(in: tree)
    return (tree, resolved)
  }

  static func rowContent(_ element: BenchmarkElement) -> Text { Text("Item \(element.id)") }

  /// Targets spread evenly over the visible rows: onto containers, between other rows.
  static func hoverTargets(
    in rows: [VisibleRow<Int>], count: Int
  ) -> [OutlineDropTarget<Int>] {
    spread(rows, count: count).map { row in
      row.isExpandable ? .onto(row.id) : .insert(into: row.parent, at: row.index)
    }
  }

  /// Up to `count` values taken at even distances, starting with the first.
  static func spread<Value>(_ values: [Value], count: Int) -> [Value] {
    guard count > 0, !values.isEmpty else { return [] }
    let step = max(1, values.count / count)
    return stride(from: 0, to: values.count, by: step).prefix(count).map { values[$0] }
  }
}

/// The state a host keeps for a mounted outline: its model, expansion and selection.
@MainActor
final class BenchmarkHost {
  var model: BenchmarkTree
  var expansion: Set<Int> = []
  var selection: Set<Int> = []
  let calls = HostCalls()
  private lazy var behavior = BenchmarkClosures.behavior(calls: calls)

  init(model: BenchmarkTree) { self.model = model }

  var expansionBinding: Binding<Set<Int>> {
    Binding(get: { self.expansion }, set: { self.expansion = $0 })
  }

  var selectionBinding: OutlineSelection<Int> {
    .multiple(Binding(get: { self.selection }, set: { self.selection = $0 }))
  }

  /// The tree and behavior for the next renderer update, as `SnagOutline.body` produces them.
  func render() -> (
    tree: OutlineTree<BenchmarkElement>, behavior: OutlineBehavior<BenchmarkElement>
  ) {
    BenchmarkClosures.bodyPass(
      roots: model.rootElements,
      children: BenchmarkClosures.children(of: model, calls: calls), behavior: behavior)
  }
}
