import Testing

@testable import GMSnagNav

/// Drives the rename-restart owner without a native outline.
@MainActor
@Suite struct RenameRestartTests {
  let restart = OutlineRenameRestart<String>()
  /// The elements that may be renamed again; the host's policy and selection in one.
  let allowed: Set<String> = ["a", "b"]
  /// The elements named again, in order.
  final class Log { var restarted: [String] = [] }
  let log = Log()

  private func update(allowing allowed: Set<String>? = nil) {
    let allowed = allowed ?? self.allowed
    let log = log
    restart.update(
      canRestart: { allowed.contains($0) },
      restart: { log.restarted.append($0) })
  }

  @Test func restartsAfterTheNextUpdate() async {
    restart.request("a")
    #expect(restart.pendingID == "a")
    await restart.settled()
    #expect(log.restarted.isEmpty)
    update()
    await restart.settled()
    #expect(log.restarted == ["a"])
    #expect(restart.pendingID == nil)
  }

  @Test func aNewerRequestReplacesTheScheduledOne() async {
    restart.request("a")
    update()
    restart.request("b")
    update()
    await restart.settled()
    #expect(log.restarted == ["b"])
  }

  @Test func cancellingDropsTheScheduledRestart() async {
    restart.request("a")
    update()
    restart.cancel()
    await restart.settled()
    #expect(log.restarted.isEmpty)
    #expect(restart.pendingID == nil)
  }

  @Test func anUpdateThatRefusesTheRestartDropsIt() async {
    restart.request("a")
    update(allowing: [])
    #expect(restart.pendingID == nil)
    update()
    await restart.settled()
    #expect(log.restarted.isEmpty)
  }

  @Test func checksAgainWhenTheRestartRuns() async {
    final class Gate { var isOpen = true }
    let gate = Gate()
    let log = log
    restart.request("a")
    restart.update(
      canRestart: { _ in
        // Allowed when scheduled, refused once it runs: the host changed in between.
        defer { gate.isOpen = false }
        return gate.isOpen
      },
      restart: { log.restarted.append($0) })
    await restart.settled()
    #expect(log.restarted.isEmpty)
    #expect(restart.pendingID == nil)
  }

  @Test func furtherUpdatesDoNotScheduleItTwice() async {
    restart.request("a")
    update()
    update()
    update()
    await restart.settled()
    #expect(log.restarted == ["a"])
  }
}
