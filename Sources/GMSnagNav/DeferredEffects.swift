import Foundation

/// The kinds of one-shot effects a renderer runs after the call that caused them.
enum OutlineDeferredEffect: Hashable, Sendable {
  /// macOS: a single click on an unselectable container toggles it once the double-click
  /// interval has passed, so a double-click can still run the primary action instead.
  case toggle
  /// The outline takes the keyboard focus back after renaming ended with the keyboard, once
  /// SwiftUI has removed the text field.
  case focusReturn
  /// iOS: rows that are no longer shown leave the editing selection, after SwiftUI's update.
  case editingPrune
}

/// Owns the one-shot effects of one mounted outline that must run later than the call that
/// caused them: after a delay, or after SwiftUI's current update, which forbids changing state.
///
/// At most one effect of each kind is pending; scheduling another of the same kind replaces it.
/// Cancelling, or detaching the outline, drops pending effects, so none runs for an outline that
/// is gone.
@MainActor
final class OutlineDeferredEffects<Key: Hashable & Sendable> {
  private struct Pending {
    let token: UUID
    let task: Task<Void, Never>
  }

  private var pending: [Key: Pending] = [:]

  deinit {
    for effect in pending.values { effect.task.cancel() }
  }

  /// Whether an effect of this kind is waiting to run.
  func isPending(_ key: Key) -> Bool { pending[key] != nil }

  /// Runs `effect` after `delay`, or right after the current update if `delay` is `nil`,
  /// replacing a pending effect of the same kind.
  func schedule(
    _ key: Key, after delay: Duration? = nil, _ effect: @escaping @MainActor () -> Void
  ) {
    cancel(key)
    let token = UUID()
    let task = Task { @MainActor [weak self] in
      if let delay { try? await Task.sleep(for: delay) }
      guard !Task.isCancelled, let self, self.pending[key]?.token == token else { return }
      self.pending[key] = nil
      effect()
    }
    pending[key] = Pending(token: token, task: task)
  }

  func cancel(_ key: Key) {
    pending.removeValue(forKey: key)?.task.cancel()
  }

  /// Drops every pending effect, for example when the outline detaches.
  func cancelAll() {
    let tasks = pending.values.map(\.task)
    pending.removeAll()
    for task in tasks { task.cancel() }
  }

  /// Finishes once the effects pending now have run or were cancelled, for tests.
  func settled() async {
    for effect in Array(pending.values) { await effect.task.value }
  }
}

extension OutlineDeferredEffects {
  /// Finishes once the pending effect of this kind has run or was cancelled, for tests.
  func settled(_ key: Key) async {
    await pending[key]?.task.value
  }
}
