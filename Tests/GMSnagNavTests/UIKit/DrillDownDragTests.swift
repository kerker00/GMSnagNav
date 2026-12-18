#if os(iOS)
  import SwiftUI
  import Testing
  import UIKit

  @testable import GMSnagNav

  /// Dragging rows across drill-down levels: resting on a container opens its level, and the
  /// pushed level accepts the rows dragged from the level below.
  @MainActor
  @Suite struct DrillDownDragTests {
    final class Host {
      var roots = sampleRoots
      var opened: [String] = []
      var performed: [OutlineDropProposal<String>] = []
      /// Coordinators hold their collection views weakly, like the hosting SwiftUI view does.
      var collectionViews: [UICollectionView] = []
      var dragEvents: [OutlineDragEvent<String>] = []
    }

    let host = Host()
    /// Shared by the levels, as in a drill-down stack.
    let dragContext = OutlineDragContext<String>()

    /// A coordinator showing the level of `container`, `nil` for the root level.
    private func level(_ container: String?) -> UIKitOutlineCoordinator<TestItem, Text> {
      let coordinator = UIKitOutlineCoordinator<TestItem, Text>()
      let collectionView = SnagCollectionView(
        frame: CGRect(x: 0, y: 0, width: 320, height: 640),
        collectionViewLayout: UIKitOutlineCoordinator<TestItem, Text>.layout(
          for: .automatic, isLevel: true))
      host.collectionViews.append(collectionView)
      coordinator.attach(to: collectionView)
      update(coordinator, container: container)
      return coordinator
    }

    private func update(_ coordinator: UIKitOutlineCoordinator<TestItem, Text>, container: String?)
    {
      let host = host
      var behavior = OutlineBehavior<TestItem>()
      behavior.canDrag = { _ in true }
      behavior.dragEvents = { host.dragEvents.append($0) }
      behavior.drop = OutlineDropHandler(
        validate: { _ in .accept(.move) },
        perform: { proposal, _ in
          host.performed.append(proposal)
          return true
        })
      coordinator.update(
        with: UIKitOutlineRenderer(
          tree: OutlineTree(host.roots, children: \.children),
          selection: .single(.constant(nil)),
          expansion: .constant([]),
          behavior: behavior,
          appearance: OutlineAppearance(),
          level: OutlineLevelPresentation(
            container: container, open: { host.opened.append($0) }, close: nil),
          dragContext: dragContext,
          rowContent: { Text($0.id) }))
    }

    @Test func restingOnAContainerOpensItsLevel() async {
      let root = level(nil)
      root.springLoadingDelayOverride = .milliseconds(1)
      root.updateSpringLoading(for: .onto("a"))
      await root.springLoadingSettled()
      #expect(host.opened == ["a"])
      // A level never expands rows in place.
      #expect(root.springLoaded.isEmpty)
    }

    @Test func onlyContainersOfTheLevelOpen() async {
      let root = level(nil)
      root.springLoadingDelayOverride = .milliseconds(1)
      // a2 lies in a, not in the root level; c is a leaf.
      root.updateSpringLoading(for: .onto("a2"))
      await root.springLoadingSettled()
      root.updateSpringLoading(for: .onto("c"))
      await root.springLoadingSettled()
      #expect(host.opened.isEmpty)
    }

    @Test func aPushedLevelTakesTheRowsDraggedBelowIt() {
      let root = level(nil)
      _ = root.beginDrag(from: "c")
      let pushed = level("a")
      #expect(pushed.currentDragIDs == ["c"])

      // Empty space below the rows inserts at the end of the level's container.
      let target = pushed.dropTarget(over: nil, verticalFraction: 0, in: [])
      #expect(target == .insert(into: "a", at: 2))
      #expect(pushed.performDrop(of: pushed.currentDragIDs, at: target))
      #expect(host.performed.map(\.draggedIDs) == [["c"]])
      #expect(host.performed.map(\.target) == [.insert(into: "a", at: 2)])
    }

    @Test func endingTheDropInAnyLevelEndsTheDragForAll() throws {
      let root = level(nil)
      _ = root.beginDrag(from: "c")
      let pushed = level("a")
      let collectionView = try #require(pushed.collectionView)
      pushed.collectionView(collectionView, dropSessionDidEnd: OutlineTestDropSession())
      #expect(root.currentDragIDs.isEmpty)
    }

    @Test func theLevelsShareOneSessionThatEndsOnce() throws {
      let root = level(nil)
      let rootView = try #require(root.collectionView)
      _ = root.beginDrag(from: "c")
      root.collectionView(rootView, dropSessionDidEnter: OutlineTestDropSession())
      let pushed = level("a")
      let pushedView = try #require(pushed.collectionView)
      pushed.collectionView(pushedView, dropSessionDidEnter: OutlineTestDropSession())
      #expect(pushed.performDrop(of: pushed.currentDragIDs, at: .insert(into: "a", at: 0)))
      pushed.collectionView(pushedView, dropSessionDidEnd: OutlineTestDropSession())
      #expect(!dragContext.tracker.isActive)
      root.collectionView(rootView, dropSessionDidEnd: OutlineTestDropSession())
      #expect(dragContext.tracker.end() == nil)
      #expect(
        host.dragEvents == [.began(ids: ["c"]), .ended(ids: ["c"], outcome: .performed(.move))])
    }

    @Test func detachingALevelKeepsTheDragGoing() {
      let root = level(nil)
      _ = root.beginDrag(from: "c")
      let pushed = level("a")
      dragContext.tracker.begin()
      root.detach()
      #expect(pushed.currentDragIDs == ["c"])
      #expect(host.dragEvents == [.began(ids: ["c"])])
      #expect(dragContext.tracker.end() == OutlineDragEnd(ids: ["c"], outcome: .notDropped))
      #expect(host.dragEvents.count == 2)
    }
  }
#endif
