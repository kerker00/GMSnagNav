import Testing

@testable import GMSnagNav

/// Drives the shared spring-loading owner without a native outline.
@MainActor
@Suite struct SpringLoaderTests {
  /// Stands in for a renderer: its tree, setting and what it showed.
  final class Host {
    var tree = OutlineTree(sampleRoots, children: \.children)
    var delay: Duration? = .milliseconds(10)
    var expanded: Set<String> = []
    var opensElsewhere = false
    var openedElsewhere: [String] = []
    var shown: [(opened: [String], closed: [String])] = []
  }

  let host = Host()
  let loader: OutlineSpringLoader<String>

  init() {
    let host = host
    loader = OutlineSpringLoader(
      hooks: .init(
        toClose: { opened, parent in host.tree.springLoadedToClose(opened, targetParent: parent) },
        canOpen: { id in !host.tree.children(of: id).isEmpty },
        delay: { host.delay },
        candidate: { target in
          guard target.childIndex == nil, let id = target.parent,
            !host.tree.children(of: id).isEmpty, !host.expanded.contains(id)
          else { return nil }
          return id
        },
        openElsewhere: { id in
          guard host.opensElsewhere else { return false }
          host.openedElsewhere.append(id)
          return true
        },
        show: { opened, closed in
          host.shown.append((opened, closed))
          host.expanded.formUnion(opened)
          host.expanded.subtract(closed)
        }))
  }

  private func rest(on id: String?) async {
    loader.hover(OutlineDropTarget(parent: id, placement: .onto))
    await loader.settled()
  }

  @Test func opensTheElementTheDragRestsOnAfterTheDelay() async {
    await rest(on: "a")
    #expect(loader.opened == ["a"])
    #expect(host.shown.map(\.opened) == [["a"]])
  }

  @Test func aNewTargetSupersedesThePendingOpen() async {
    loader.hover(OutlineDropTarget(parent: "a", placement: .onto))
    // Resting between rows of the root level instead: no element to open.
    loader.hover(.insert(into: nil, at: 1))
    await loader.settled()
    #expect(loader.opened.isEmpty)
    #expect(host.shown.isEmpty)
  }

  @Test func closesWhatTheTargetLeftDeepestFirst() async {
    await rest(on: "a")
    await rest(on: "a2")
    #expect(loader.opened == ["a", "a2"])
    await rest(on: nil)
    #expect(loader.opened.isEmpty)
    #expect(host.shown.last?.closed == ["a2", "a"])
  }

  @Test func endingCancelsThePendingOpenAndClosesEverything() async {
    await rest(on: "a")
    loader.hover(OutlineDropTarget(parent: "a2", placement: .onto))
    loader.end()
    await loader.settled()
    #expect(loader.opened.isEmpty)
    #expect(host.shown.last?.closed == ["a"])
    #expect(!host.expanded.contains("a2"))
    // Ending twice changes nothing more.
    let count = host.shown.count
    loader.end()
    #expect(host.shown.count == count)
  }

  @Test func anElementThatLostItsChildrenDoesNotOpen() async {
    loader.hover(OutlineDropTarget(parent: "a", placement: .onto))
    host.tree = OutlineTree([.group("a"), .leaf("c")], children: \.children)
    await loader.settled()
    #expect(loader.opened.isEmpty)
    #expect(host.shown.isEmpty)
  }

  @Test func turningSpringLoadingOffEndsItAndKeepsTheTarget() async {
    await rest(on: "a")
    host.delay = nil
    loader.resync()
    #expect(loader.opened.isEmpty)
    #expect(host.shown.last?.closed == ["a"])
    // Turned on again, the drag still resting on "a" opens it again.
    host.delay = .milliseconds(10)
    loader.resync()
    await loader.settled()
    #expect(loader.opened == ["a"])
  }

  @Test func aChangedDelayRestartsThePendingOpen() async {
    loader.hover(OutlineDropTarget(parent: "a", placement: .onto))
    host.delay = .milliseconds(20)
    loader.resync()
    await loader.settled()
    #expect(loader.opened == ["a"])
    #expect(host.shown.count == 1)
  }

  @Test func elementsOpenedElsewhereAreNotTracked() async {
    host.opensElsewhere = true
    await rest(on: "a")
    #expect(host.openedElsewhere == ["a"])
    #expect(loader.opened.isEmpty)
    #expect(host.shown.isEmpty)
  }
}
