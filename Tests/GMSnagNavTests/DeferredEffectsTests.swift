import Testing

@testable import GMSnagNav

/// Drives the owner of one-shot deferred effects without a native outline.
@MainActor
@Suite struct DeferredEffectsTests {
  let effects = OutlineDeferredEffects<String>()
  final class Log { var ran: [String] = [] }
  let log = Log()

  private func schedule(_ key: String, as name: String? = nil, after delay: Duration? = nil) {
    let log = log
    effects.schedule(key, after: delay) { log.ran.append(name ?? key) }
  }

  @Test func runsAfterTheCurrentCallNotDuringIt() async {
    schedule("focus")
    #expect(log.ran.isEmpty)
    #expect(effects.isPending("focus"))
    await effects.settled()
    #expect(log.ran == ["focus"])
    #expect(!effects.isPending("focus"))
  }

  @Test func waitsForTheDelay() async {
    schedule("toggle", after: .milliseconds(10))
    await Task.yield()
    #expect(log.ran.isEmpty)
    await effects.settled("toggle")
    #expect(log.ran == ["toggle"])
  }

  @Test func aNewEffectOfTheSameKindReplacesThePendingOne() async {
    schedule("prune", as: "old", after: .milliseconds(10))
    schedule("prune", as: "new")
    await effects.settled()
    #expect(log.ran == ["new"])
  }

  @Test func kindsDoNotReplaceEachOther() async {
    schedule("toggle", after: .milliseconds(10))
    schedule("focus")
    await effects.settled()
    #expect(Set(log.ran) == ["toggle", "focus"])
  }

  @Test func cancellingDropsOnlyThatKind() async {
    schedule("toggle", after: .milliseconds(10))
    schedule("focus")
    effects.cancel("toggle")
    await effects.settled()
    #expect(log.ran == ["focus"])
  }

  @Test func cancellingAllDropsEveryPendingEffect() async {
    schedule("toggle", after: .milliseconds(10))
    schedule("focus")
    effects.cancelAll()
    await effects.settled()
    #expect(log.ran.isEmpty)
    #expect(!effects.isPending("toggle") && !effects.isPending("focus"))
  }

  @Test func settlingWithNothingPendingReturns() async {
    await effects.settled()
    await effects.settled("focus")
    #expect(log.ran.isEmpty)
  }
}
