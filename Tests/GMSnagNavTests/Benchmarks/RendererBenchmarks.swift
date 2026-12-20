import SwiftUI
import Testing

@testable import GMSnagNav

/// A renderer under measurement: a coordinator with its native view, without a window.
@MainActor
protocol BenchmarkDriver: AnyObject {
  /// The layer name in the results, such as `L2-appkit`.
  static var layer: String { get }

  init(host: BenchmarkHost)

  /// Hands the host's current state to the coordinator, as a SwiftUI update would.
  func update()

  /// The work of hovering over `rows` while dragging `ids`.
  func hover(dragging ids: [Int], over rows: [VisibleRow<Int>], count: Int) -> BenchmarkHover

  /// Detaches the coordinator from its view.
  func tearDown()
}

/// One drag over the outline: started untimed, hovered timed, ended untimed.
struct BenchmarkHover {
  let prepare: () -> Void
  let hover: () -> Void
  let finish: () -> Void
}

/// Layer 2 of the 0.10 measurement plan: the AppKit and UIKit coordinators with their native
/// views, without a window, so without drawing.
///
/// Opt-in like ``CoreBenchmarks``. On macOS this measures the AppKit renderer; in the iOS
/// simulator, the UIKit renderer:
///
/// ```sh
/// GMSNAGNAV_BENCHMARK=all swift test -c release -Xswiftc -enable-testing \
///   --filter RendererBenchmarks
/// ```
///
/// With `xcodebuild`, pass the variables with the `TEST_RUNNER_` prefix, for example
/// `TEST_RUNNER_GMSNAGNAV_BENCHMARK=all`.
@Suite(
  .serialized,
  .enabled(if: BenchmarkConfiguration.isEnabled, "Set GMSNAGNAV_BENCHMARK to run benchmarks"))
@MainActor struct RendererBenchmarks {
  @Test func rendererBaseline() throws {
    #if os(macOS)
      try measure(with: AppKitBenchmarkDriver.self)
    #else
      try measure(with: UIKitBenchmarkDriver.self)
    #endif
  }

  private enum Plan {
    static let descendantsToMove = 1_000
    static let siblingsToReverse = 1_000
    static let insertedAndDeleted = 100
    static let hoverProposals = 100
    static let manySelected = 1_000
  }

  private func measure<Driver: BenchmarkDriver>(with driver: Driver.Type) throws {
    let configuration = try #require(BenchmarkConfiguration.current)
    let run = BenchmarkRun(layer: Driver.layer, configuration: configuration)
    for shape in configuration.shapes {
      for size in configuration.sizes {
        autoreleasepool { measure(Driver.self, shape: shape, size: size, in: run) }
        try run.save(version: GMSnagNav.version)
      }
    }
    try run.write(version: GMSnagNav.version)
  }

  private func measure<Driver: BenchmarkDriver>(
    _: Driver.Type, shape: BenchmarkShape, size: Int, in run: BenchmarkRun
  ) {
    let original = BenchmarkTree(shape: shape, size: size)
    let host = BenchmarkHost(model: original)
    let reference = OutlineTree(original.rootElements, children: original.childElements)
    let containers = original.containers()
    let everything = Set(containers)
    let updated = original.updatingValues()
    let reversed = original.reversingSiblings(upTo: Plan.siblingsToReverse)
    let moved = original.movingSubtree(closestTo: Plan.descendantsToMove)
    let changed = original.insertingAndDeleting(Plan.insertedAndDeleted)

    func record<Result>(
      _ operation: String, expansion: String, note: String? = nil,
      prepare: () -> Void = {}, finish: () -> Void = {}, body: () -> Result
    ) {
      run.measure(
        operation, shape: shape, size: size, expansion: expansion, calls: host.calls,
        note: note, prepare: prepare, finish: finish, body)
    }

    let states: [(name: String, expanded: Set<Int>)] =
      containers.isEmpty
      ? [("collapsed", [])] : [("collapsed", []), ("expanded", everything)]
    for (state, expanded) in states {
      let rows = reference.visibleRows(expanded: expanded)

      // The first update of a new outline.
      var mounted: Driver?
      record(
        "mount", expansion: state, note: "\(rows.count) rows",
        prepare: {
          host.model = original
          host.expansion = expanded
          host.selection = []
          mounted = Driver(host: host)
        },
        finish: {
          mounted?.tearDown()
          mounted = nil
        },
        body: { mounted?.update() })

      let driver = Driver(host: host)
      defer { driver.tearDown() }
      host.model = original
      host.expansion = expanded
      host.selection = []
      driver.update()

      // Host changes, each from the original model.
      func change(_ operation: String, note: String? = nil, to model: BenchmarkTree) {
        record(
          operation, expansion: state, note: note,
          prepare: {
            host.model = original
            driver.update()
          },
          body: {
            host.model = model
            driver.update()
          })
      }
      change("update, same structure", to: updated)
      change(
        "reverse siblings", note: "\(reversed.reversed) siblings reversed", to: reversed.tree)
      if let moved {
        change(
          "move subtree", note: "\(moved.descendants) descendants moved", to: moved.tree)
      } else {
        run.skip(
          "move subtree", shape: shape, size: size, expansion: state, note: "no containers")
      }
      change(
        "insert and delete",
        note: "\(Plan.insertedAndDeleted) inserted, \(Plan.insertedAndDeleted) deleted",
        to: changed)
      host.model = original
      driver.update()

      // Selection by the host, and drags of the selection. Pinned rows cannot be dragged, so a
      // drag from one carries nothing: the groups use movable rows only.
      let movable = rows.map(\.id).filter {
        !BenchmarkClosures.isPinned(BenchmarkElement(id: $0))
      }
      let many = BenchmarkClosures.spread(
        movable, count: min(Plan.manySelected, movable.count / 2))
      var groups: [[Int]] = movable.isEmpty ? [] : [[movable[movable.count / 2]]]
      if many.count > 1 { groups.append(many) }
      let skipped = (movable.isEmpty ? ["1"] : []) + (many.count > 1 ? [] : ["many"])
      for group in skipped {
        let note = "\(movable.count) movable visible rows"
        run.skip(
          "select \(group)", shape: shape, size: size, expansion: state, note: note)
        run.skip(
          "drop hover, \(group) dragged", shape: shape, size: size, expansion: state,
          note: note)
      }
      for selected in groups {
        record(
          "select \(selected.count)", expansion: state,
          prepare: {
            host.selection = []
            driver.update()
          },
          body: {
            host.selection = Set(selected)
            driver.update()
          })
      }

      // Hovering during a drag of the selected rows.
      for dragged in groups {
        host.selection = Set(dragged)
        driver.update()
        let hover = driver.hover(dragging: dragged, over: rows, count: Plan.hoverProposals)
        record(
          "drop hover, \(dragged.count) dragged", expansion: state,
          note: "\(min(Plan.hoverProposals, rows.count)) positions", prepare: hover.prepare,
          finish: hover.finish, body: hover.hover)
      }
      host.selection = []
      driver.update()

      // Expansion changes, from the collapsed state.
      guard state == "collapsed", !containers.isEmpty else { continue }
      func expand(_ operation: String, note: String, from: Set<Int>, to: Set<Int>) {
        record(
          operation, expansion: "collapsed", note: note,
          prepare: {
            host.expansion = from
            driver.update()
          },
          body: {
            host.expansion = to
            driver.update()
          })
      }
      expand(
        "expand all", note: "\(containers.count) containers", from: [], to: everything)
      expand(
        "collapse all", note: "\(containers.count) containers", from: everything, to: [])
      let largest = reference.roots.filter(reference.isExpandable).max {
        reference.children(of: $0).count < reference.children(of: $1).count
      }
      if let largest {
        expand(
          "expand one", note: "\(reference.children(of: largest).count) children", from: [],
          to: [largest])
      }
      host.expansion = expanded
      driver.update()
    }
  }
}

#if os(macOS)
  import AppKit

  /// The AppKit renderer with a window-less `NSOutlineView` in a sidebar-sized scroll view.
  ///
  /// Without the scroll view, the outline view would treat every row as visible and create a
  /// cell for each, which no app on screen does.
  @MainActor
  final class AppKitBenchmarkDriver: BenchmarkDriver {
    static let layer = "L2-appkit"

    let host: BenchmarkHost
    let scrollView = NSScrollView(frame: CGRect(x: 0, y: 0, width: 320, height: 640))
    let outlineView = SnagOutlineView(frame: CGRect(x: 0, y: 0, width: 320, height: 640))
    let coordinator = OutlineCoordinator<BenchmarkElement, Text>()

    init(host: BenchmarkHost) {
      self.host = host
      let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("column"))
      column.width = 300
      outlineView.addTableColumn(column)
      outlineView.outlineTableColumn = column
      scrollView.documentView = outlineView
      coordinator.attach(to: outlineView)
    }

    func update() {
      let (tree, behavior) = host.render()
      coordinator.update(
        with: AppKitOutlineRenderer(
          tree: tree, selection: host.selectionBinding, expansion: host.expansionBinding,
          behavior: behavior, appearance: OutlineAppearance(), springLoading: .disabled,
          rowContent: BenchmarkClosures.rowContent))
    }

    /// AppKit's proposals for positions over the rows: onto containers, between other rows.
    func hover(
      dragging ids: [Int], over rows: [VisibleRow<Int>], count: Int
    ) -> BenchmarkHover {
      var items: [Int: Any] = [:]
      for row in 0..<outlineView.numberOfRows {
        if let item = outlineView.item(atRow: row) as? NodeBox<Int> { items[item.id] = item }
      }
      let proposals = BenchmarkClosures.hoverTargets(in: rows, count: count).map { target in
        (
          item: target.parent.flatMap { items[$0] },
          childIndex: target.childIndex ?? NSOutlineViewDropOnItemIndex
        )
      }
      return BenchmarkHover(
        prepare: { self.coordinator.dragBegan(with: ids) },
        hover: {
          for proposal in proposals {
            _ = self.coordinator.validateDrop(
              of: ids, onto: proposal.item, childIndex: proposal.childIndex)
          }
        },
        finish: { self.coordinator.endDrag() })
    }

    func tearDown() { coordinator.detach() }
  }
#endif

#if os(iOS)
  import UIKit

  /// The UIKit renderer with a window-less `UICollectionView`, as the coordinator tests use it.
  @MainActor
  final class UIKitBenchmarkDriver: BenchmarkDriver {
    static let layer = "L2-uikit"

    let host: BenchmarkHost
    let coordinator = UIKitOutlineCoordinator<BenchmarkElement, Text>()
    let collectionView = SnagCollectionView(
      frame: CGRect(x: 0, y: 0, width: 320, height: 640),
      collectionViewLayout: UIKitOutlineCoordinator<BenchmarkElement, Text>.layout(for: .sidebar))

    init(host: BenchmarkHost) {
      self.host = host
      coordinator.attach(to: collectionView)
    }

    func update() {
      let (tree, behavior) = host.render()
      coordinator.update(
        with: UIKitOutlineRenderer(
          tree: tree, selection: host.selectionBinding, expansion: host.expansionBinding,
          behavior: behavior, appearance: OutlineAppearance(), springLoading: .disabled,
          rowContent: BenchmarkClosures.rowContent),
        layoutDirection: .leftToRight)
    }

    /// UIKit's drop session updates at positions over the rows: alternately the middle of a row
    /// (onto it) and its top edge (between rows), through the same path as a finger.
    func hover(
      dragging ids: [Int], over rows: [VisibleRow<Int>], count: Int
    ) -> BenchmarkHover {
      collectionView.layoutIfNeeded()
      let indices = BenchmarkClosures.spread(Array(rows.indices), count: count)
      let locations = indices.enumerated().map { position, index in
        let frame =
          collectionView.layoutAttributesForItem(at: IndexPath(item: index, section: 0))?.frame
          ?? .zero
        return CGPoint(x: frame.midX, y: position.isMultiple(of: 2) ? frame.midY : frame.minY + 1)
      }
      let session = OutlineTestDropSession()
      return BenchmarkHover(
        prepare: {
          _ = self.coordinator.beginDrag(from: ids[0])
          self.coordinator.collectionView(self.collectionView, dropSessionDidEnter: session)
        },
        hover: {
          for location in locations {
            session.location = location
            _ = self.coordinator.collectionView(
              self.collectionView, dropSessionDidUpdate: session, withDestinationIndexPath: nil)
          }
        },
        finish: {
          self.coordinator.collectionView(self.collectionView, dropSessionDidEnd: session)
        })
    }

    func tearDown() { coordinator.detach() }
  }
#endif
