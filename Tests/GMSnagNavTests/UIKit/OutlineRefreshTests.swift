#if os(iOS)
  import Testing
  import UIKit

  @testable import GMSnagNav

  /// Pull to refresh on a real, window-less `UICollectionView`.
  @MainActor
  @Suite struct OutlineRefreshTests {
    /// A reload that waits until the test lets it finish.
    @MainActor final class Reload {
      private(set) var calls = 0
      private(set) var finishedCancelled: [Bool] = []
      private var waiting: [Int: CheckedContinuation<Void, Never>] = [:]

      func run() async {
        calls += 1
        let call = calls
        await withCheckedContinuation { waiting[call] = $0 }
        finishedCancelled.append(Task.isCancelled)
      }

      /// Lets call `call`, counted from 1, return.
      func finish(_ call: Int) {
        waiting.removeValue(forKey: call)?.resume()
      }
    }

    let refresh = OutlineRefresh()
    let reload = Reload()
    let collectionView = UICollectionView(
      frame: CGRect(x: 0, y: 0, width: 320, height: 640),
      collectionViewLayout: UICollectionViewFlowLayout())

    init() {
      refresh.attach(to: collectionView)
    }

    private var action: OutlineRefresh.Action {
      { [reload] in await reload.run() }
    }

    /// Gives the refresh task time to start or end.
    private func settle(until condition: () -> Bool) async {
      for _ in 0..<1000 where !condition() { await Task.yield() }
    }

    @Test func showsTheControlOnlyWithAnAction() {
      #expect(collectionView.refreshControl == nil)
      refresh.update(action: action)
      #expect(collectionView.refreshControl === refresh.control)
      refresh.update(action: nil)
      #expect(collectionView.refreshControl == nil)
      refresh.update(action: action, isEnabled: false)
      #expect(collectionView.refreshControl == nil)
    }

    @Test func runsOneRefreshAtATime() async {
      refresh.update(action: action)
      refresh.control.sendActions(for: .valueChanged)
      refresh.begin()
      await settle { reload.calls > 0 }
      #expect(reload.calls == 1)
      #expect(refresh.isRefreshing)

      reload.finish(1)
      await settle { !refresh.isRefreshing }
      #expect(!refresh.isRefreshing)
      #expect(reload.finishedCancelled == [false])

      refresh.begin()
      await settle { reload.calls > 1 }
      #expect(reload.calls == 2)
      reload.finish(2)
      await settle { !refresh.isRefreshing }
    }

    @Test func keepsTheControlUntilTheRunningRefreshEnds() async {
      refresh.update(action: action)
      refresh.begin()
      await settle { reload.calls > 0 }

      refresh.update(action: nil)
      #expect(collectionView.refreshControl === refresh.control)
      // Without an action, a pull starts nothing.
      refresh.begin()
      #expect(reload.calls == 1)

      reload.finish(1)
      await settle { !refresh.isRefreshing }
      #expect(collectionView.refreshControl == nil)
    }

    @Test func cancelsAndIgnoresALateResult() async {
      refresh.update(action: action)
      refresh.begin()
      await settle { reload.calls > 0 }

      refresh.cancel()
      #expect(!refresh.isRefreshing)
      #expect(collectionView.refreshControl === refresh.control)

      // A new pull runs while the cancelled reload is still out.
      refresh.begin()
      await settle { reload.calls > 1 }
      #expect(refresh.isRefreshing)

      reload.finish(1)
      await settle { reload.finishedCancelled.count == 1 }
      #expect(reload.finishedCancelled == [true])
      #expect(refresh.isRefreshing)

      reload.finish(2)
      await settle { !refresh.isRefreshing }
      #expect(reload.finishedCancelled == [true, false])
    }

    @Test func ignoresPullsWhileDisabled() async {
      refresh.update(action: action, isEnabled: false)
      refresh.begin()
      await settle { reload.calls > 0 }
      #expect(reload.calls == 0)
      #expect(!refresh.isRefreshing)
    }
  }
#endif
