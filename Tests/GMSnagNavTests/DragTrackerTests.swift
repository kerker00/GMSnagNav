import Testing

@testable import GMSnagNav

/// Drives the drag session tracker without a native outline.
@MainActor
@Suite struct DragTrackerTests {
  let tracker = OutlineDragTracker<String>()
  /// Stand-ins for two destinations, such as two drill-down levels.
  final class Destination {}
  let level = Destination()
  let pushed = Destination()

  private func id(_ destination: Destination) -> ObjectIdentifier { ObjectIdentifier(destination) }

  @Test func preparingIsNotBeginning() {
    tracker.prepare(["a"])
    #expect(tracker.ids == ["a"])
    #expect(!tracker.isActive)
    // A long press that only opened the menu: the next drag replaces it without an end.
    #expect(tracker.prepare(["b"]) == nil)
    #expect(tracker.end() == nil)
    #expect(tracker.ids.isEmpty)
  }

  @Test func beginsOnceAndEndsOnce() {
    tracker.prepare(["a", "c"])
    #expect(tracker.begin() == ["a", "c"])
    #expect(tracker.begin() == nil)
    #expect(tracker.isActive)
    #expect(tracker.end() == OutlineDragEnd(ids: ["a", "c"], outcome: .notDropped))
    // Every further report of the same end, for example from another level, does nothing.
    #expect(tracker.end() == nil)
    #expect(!tracker.isActive)
    #expect(tracker.ids.isEmpty)
  }

  @Test func aDragThatCarriesNothingNeverBegins() {
    tracker.prepare([])
    #expect(tracker.begin() == nil)
    #expect(tracker.end() == nil)
  }

  @Test func beginningWithoutPreparingDoesNothing() {
    #expect(tracker.begin() == nil)
    #expect(tracker.end() == nil)
  }

  @Test func addedElementsComeAlongOnce() {
    tracker.prepare(["a"])
    tracker.add(["c", "a"])
    #expect(tracker.begin() == ["a", "c"])
    tracker.add(["b"])
    #expect(tracker.end()?.ids == ["a", "c", "b"])
  }

  @Test func aStaleDragEndsBeforeTheNextOneStarts() {
    tracker.prepare(["a"])
    tracker.begin()
    let stale = tracker.prepare(["b"])
    #expect(stale == OutlineDragEnd(ids: ["a"], outcome: .notDropped))
    #expect(tracker.begin() == ["b"])
    #expect(tracker.end()?.ids == ["b"])
  }

  @Test(arguments: [OutlineDropOperation.move, .copy])
  func aPerformedDropIsTheOutcome(operation: OutlineDropOperation) {
    tracker.prepare(["a"])
    tracker.begin()
    tracker.recordProposal(allowed: false, at: id(level))
    tracker.recordDrop(performed: true, operation: operation)
    #expect(tracker.end()?.outcome == .performed(operation))
  }

  @Test func aDeclinedDropIsRejected() {
    tracker.prepare(["a"])
    tracker.begin()
    tracker.recordDrop(performed: false, operation: .move)
    #expect(tracker.end()?.outcome == .rejected)
  }

  @Test func releasedOverAForbiddenTargetIsRejected() {
    tracker.prepare(["a"])
    tracker.begin()
    tracker.recordProposal(allowed: false, at: id(level))
    #expect(tracker.end()?.outcome == .rejected)
  }

  @Test func aForbiddenTargetThatWasLeftNoLongerCounts() {
    tracker.prepare(["a"])
    tracker.begin()
    tracker.recordProposal(allowed: false, at: id(level))
    tracker.recordExit(from: id(level))
    #expect(tracker.end()?.outcome == .notDropped)

    tracker.prepare(["a"])
    tracker.begin()
    tracker.recordProposal(allowed: false, at: id(level))
    tracker.recordProposal(allowed: true, at: id(level))
    #expect(tracker.end()?.outcome == .notDropped)
  }

  @Test func anotherLevelsExitDoesNotClearAForbiddenTarget() {
    tracker.prepare(["a"])
    tracker.begin()
    // The drag enters the pushed level before the level below reports its exit.
    tracker.recordProposal(allowed: false, at: id(pushed))
    tracker.recordExit(from: id(level))
    #expect(tracker.end()?.outcome == .rejected)
  }

  /// Records what the tracker reports to the host.
  final class Events {
    var all: [OutlineDragEvent<String>] = []
  }

  private func recording() -> Events {
    let events = Events()
    tracker.report = { events.all.append($0) }
    return events
  }

  @Test func reportsTheBeginAndTheEndOnce() {
    let events = recording()
    tracker.prepare(["a"])
    #expect(events.all.isEmpty)
    tracker.begin()
    tracker.add(["c"])
    tracker.recordDrop(performed: true, operation: .copy)
    tracker.end()
    tracker.end()
    #expect(
      events.all == [.began(ids: ["a"]), .ended(ids: ["a", "c"], outcome: .performed(.copy))])
  }

  @Test func reportsNothingForADragThatNeverBegan() {
    let events = recording()
    tracker.prepare(["a"])
    tracker.prepare(["b"])
    tracker.end()
    #expect(events.all.isEmpty)
  }

  @Test func reportsTheEndOfAStaleDragBeforeTheNextBegins() {
    let events = recording()
    tracker.prepare(["a"])
    tracker.begin()
    tracker.prepare(["b"])
    tracker.begin()
    #expect(
      events.all == [
        .began(ids: ["a"]), .ended(ids: ["a"], outcome: .notDropped), .began(ids: ["b"]),
      ])
  }

  @Test func reportsAnEndOutsideAnUpdateOnTheNextTurn() async {
    let events = recording()
    tracker.prepare(["a"])
    tracker.begin()
    #expect(tracker.endOutsideUpdate() == OutlineDragEnd(ids: ["a"], outcome: .notDropped))
    #expect(events.all == [.began(ids: ["a"])])
    #expect(tracker.endOutsideUpdate() == nil)
    await tracker.reportsSettled()
    #expect(events.all == [.began(ids: ["a"]), .ended(ids: ["a"], outcome: .notDropped)])
    // The host still hears of later drags.
    tracker.prepare(["b"])
    tracker.begin()
    #expect(events.all.last == .began(ids: ["b"]))
  }

  @Test func reportsBeforeTheBeginAreIgnored() {
    tracker.prepare(["a"])
    tracker.recordDrop(performed: true, operation: .move)
    tracker.recordProposal(allowed: false, at: id(level))
    tracker.begin()
    #expect(tracker.end()?.outcome == .notDropped)
  }
}
