#if os(iOS)
  import SwiftUI
  import Testing
  import UIKit

  @testable import GMSnagNav

  /// The editing mode of `outlineEditing(_:selection:canSelect:)`, driven through the UIKit
  /// coordinator with a real, window-less `UICollectionView`.
  @MainActor
  @Suite struct OutlineEditingTests {
    final class Host {
      var roots = sampleRoots
      var expansion: Set<String> = ["a"]
      var single: String?
      var isEditing = true
      var picked: Set<String> = []
      var isSelectable: (TestItem) -> Bool = { _ in true }
      var canPick: ((TestItem) -> Bool)?
      var sectionTitle: ((TestItem) -> String?)?
      var primaryActions: [Set<String>] = []
      var opened: [String] = []
      var canDrag: ((TestItem) -> Bool)?
    }

    let host = Host()
    let coordinator = UIKitOutlineCoordinator<TestItem, Text>()
    let collectionView = SnagCollectionView(
      frame: CGRect(x: 0, y: 0, width: 320, height: 640),
      collectionViewLayout: UIKitOutlineCoordinator<TestItem, Text>.layout(for: .sidebar))

    init() {
      coordinator.attach(to: collectionView)
    }

    /// Updates the coordinator; `level` shows the children of a container, as a drill-down level.
    private func update(level container: String?? = .none) {
      let host = host
      var behavior = OutlineBehavior<TestItem>()
      behavior.isSelectable = host.isSelectable
      behavior.sectionTitle = host.sectionTitle
      behavior.canDrag = host.canDrag
      behavior.primaryAction = { host.primaryActions.append($0) }
      behavior.trailingSwipeActions = OutlineSwipeActions(
        actions: { _ in [.action("Delete") {}] }, allowsFullSwipe: true)
      behavior.editing = OutlineEditing(
        isEditing: host.isEditing,
        selection: Binding(get: { host.picked }, set: { host.picked = $0 }),
        canSelect: host.canPick)
      let level = container.map { container in
        OutlineLevelPresentation<String>(
          container: container, open: { host.opened.append($0) }, close: nil)
      }
      coordinator.update(
        with: UIKitOutlineRenderer(
          tree: OutlineTree(host.roots, children: \.children),
          selection: .single(Binding(get: { host.single }, set: { host.single = $0 })),
          expansion: Binding(get: { host.expansion }, set: { host.expansion = $0 }),
          behavior: behavior,
          appearance: OutlineAppearance(),
          level: level,
          rowContent: { Text($0.id) }))
    }

    private func indexPath(_ id: String) throws -> IndexPath {
      let dataSource = try #require(
        collectionView.dataSource as? UICollectionViewDiffableDataSource<Int, String>)
      return try #require(dataSource.indexPath(for: id))
    }

    /// Taps a row the way UIKit does: ask first, then select or deselect and report it.
    private func tap(_ id: String) throws {
      let indexPath = try indexPath(id)
      if collectionView.indexPathsForSelectedItems?.contains(indexPath) == true {
        collectionView.deselectItem(at: indexPath, animated: false)
        coordinator.collectionView(collectionView, didDeselectItemAt: indexPath)
      } else if coordinator.collectionView(collectionView, shouldSelectItemAt: indexPath) {
        collectionView.selectItem(at: indexPath, animated: false, scrollPosition: [])
        coordinator.collectionView(collectionView, didSelectItemAt: indexPath)
      }
    }

    @Test func tapsPickRowsWithoutChangingTheNormalSelection() throws {
      host.single = "c"
      // Containers that the normal selection excludes can still be picked.
      host.isSelectable = { $0.children == nil }
      update()
      #expect(collectionView.isEditing)
      #expect(coordinator.selectedItemIDs.isEmpty)

      try tap("a")
      update()
      try tap("a1")
      update()
      #expect(host.picked == ["a", "a1"])
      #expect(host.single == "c")

      try tap("a")
      update()
      #expect(host.picked == ["a1"])
    }

    @Test func endingEditingShowsTheNormalSelectionAgain() throws {
      host.single = "c"
      host.picked = ["a", "b"]
      update()
      #expect(Set(coordinator.selectedItemIDs) == ["a", "b"])

      host.isEditing = false
      update()
      #expect(!collectionView.isEditing)
      #expect(coordinator.selectedItemIDs == ["c"])
      // The host clears its picked rows; the outline leaves them alone.
      #expect(host.picked == ["a", "b"])
    }

    @Test func respectsTheHostsRuleAndSkipsSectionHeaders() throws {
      host.sectionTitle = { $0.id == "a" ? "A" : nil }
      host.canPick = { $0.id != "c" }
      update()
      #expect(!coordinator.collectionView(collectionView, shouldSelectItemAt: try indexPath("a")))
      #expect(!coordinator.collectionView(collectionView, shouldSelectItemAt: try indexPath("c")))
      #expect(coordinator.collectionView(collectionView, shouldSelectItemAt: try indexPath("b")))
    }

    @Test func pausesSwipeActionsAndPrimaryActions() throws {
      update()
      #expect(coordinator.swipeActionsConfiguration(at: try indexPath("c"), edge: .trailing) == nil)
      coordinator.collectionView(collectionView, performPrimaryActionForItemAt: try indexPath("c"))
      #expect(host.primaryActions.isEmpty)

      host.isEditing = false
      update()
      #expect(coordinator.swipeActionsConfiguration(at: try indexPath("c"), edge: .trailing) != nil)
    }

    @Test func menusAndDragsActOnThePickedRows() {
      host.canDrag = { _ in true }
      host.picked = ["a1", "c"]
      update()
      #expect(coordinator.activatedIDs(for: "c") == ["a1", "c"])
      #expect(coordinator.activatedIDs(for: "b") == ["b"])
      _ = coordinator.beginDrag(from: "c")
      #expect(coordinator.currentDragIDs == ["a1", "c"])
    }

    @Test func collapsingAContainerDropsTheRowsItHides() async {
      host.picked = ["a1", "a2", "c"]
      update()
      host.expansion = []
      update()
      await coordinator.deferredEffectsSettled()
      #expect(host.picked == ["c"])
    }

    @Test func detachingDropsAPendingPrune() async {
      host.picked = ["a1", "a2", "c"]
      update()
      host.expansion = []
      update()
      coordinator.detach()
      await coordinator.deferredEffectsSettled()
      #expect(host.picked == ["a1", "a2", "c"])
    }

    @Test func aLevelPicksContainersInsteadOfOpeningThem() throws {
      update(level: "a")
      try tap("a2")
      update(level: "a")
      #expect(host.picked == ["a2"])
      #expect(host.opened.isEmpty)

      host.isEditing = false
      update(level: "a")
      #expect(!coordinator.collectionView(collectionView, shouldSelectItemAt: try indexPath("a2")))
      #expect(host.opened == ["a2"])
    }
  }
#endif
