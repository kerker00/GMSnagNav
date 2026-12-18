#if os(iOS)
  import SwiftUI
  import UIKit

  /// Connects SwiftUI's refresh action, set with `refreshable(action:)`, to a native refresh
  /// control on the outline's collection view.
  ///
  /// Pulling the list down runs the action once; the control spins until it returns. Pulls while
  /// the action runs start nothing new. When the host removes the action during a refresh, the
  /// control stays until that refresh ends. Removing the outline cancels the running action's
  /// task.
  @MainActor
  final class OutlineRefresh {
    /// The reload to run; SwiftUI's `RefreshAction`, or a stand-in in tests.
    typealias Action = @MainActor () async -> Void

    private weak var collectionView: UICollectionView?
    let control = UIRefreshControl()
    private var action: Action?
    private var isEnabled = true
    private var task: Task<Void, Never>?
    /// Identifies the running refresh, so a cancelled one that returns late ends nothing.
    private var generation = 0

    /// Whether a refresh started by the user is running.
    var isRefreshing: Bool { task != nil }

    init() {
      control.addAction(
        UIAction { [weak self] _ in self?.begin() }, for: .valueChanged)
    }

    /// Takes SwiftUI's refresh action from the environment.
    func update(refreshAction action: RefreshAction?, isEnabled: Bool = true) {
      var wrapped: Action?
      if let action { wrapped = { await action() } }
      update(action: wrapped, isEnabled: isEnabled)
    }

    func attach(to collectionView: UICollectionView) {
      self.collectionView = collectionView
      apply()
    }

    /// Takes the host's current action; `isEnabled` false hides the control, for example while
    /// the outline is being edited.
    func update(action: Action?, isEnabled: Bool = true) {
      self.action = action
      self.isEnabled = isEnabled
      apply()
    }

    /// Ends a running refresh without waiting for its result.
    func cancel() {
      task?.cancel()
      task = nil
      generation += 1
      control.endRefreshing()
      apply()
    }

    private func apply() {
      guard let collectionView else { return }
      let wanted = action != nil && isEnabled
      if wanted || task != nil {
        if collectionView.refreshControl !== control { collectionView.refreshControl = control }
      } else if collectionView.refreshControl === control {
        collectionView.refreshControl = nil
      }
    }

    /// Runs the action for a pull, unless a refresh is running already.
    func begin() {
      guard task == nil, let action, isEnabled else {
        if task == nil { control.endRefreshing() }
        return
      }
      generation += 1
      let generation = generation
      task = Task { [weak self] in
        await action()
        self?.finish(generation)
      }
    }

    private func finish(_ generation: Int) {
      guard task != nil, generation == self.generation else { return }
      task = nil
      control.endRefreshing()
      apply()
    }
  }
#endif
