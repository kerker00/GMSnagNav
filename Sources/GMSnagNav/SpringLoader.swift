import Foundation

/// Owns spring-loading for one mounted outline: the pending open, its timer, and the elements
/// opened temporarily during the current drag.
///
/// While dragging, resting on a collapsed element opens it after a delay, like spring-loaded
/// folders in the Finder; moving elsewhere closes it again. The renderers supply what differs
/// between the platforms through ``Hooks``: the delay, which element a target would open, and how
/// the outline shows a change. This type decides when, and makes sure a pending open never fires
/// after it was superseded, cancelled or ended.
@MainActor
final class OutlineSpringLoader<ID: Hashable & Sendable> {
  struct Hooks {
    /// Of the opened elements, the ones a drop target with this parent has left, deepest first;
    /// see `OutlineTree.springLoadedToClose(_:targetParent:)`.
    var toClose: @MainActor (_ opened: [ID], _ targetParent: ID?) -> [ID]
    /// Whether the element can still open: it exists and has children.
    var canOpen: @MainActor (ID) -> Bool
    /// The delay before a hovered element opens, or `nil` while spring-loading is off.
    var delay: @MainActor () -> Duration?
    /// The collapsed element a drop target would open, if any.
    var candidate: @MainActor (OutlineDropTarget<ID>) -> ID?
    /// Opens an element somewhere other than in place, such as a drill-down level, and returns
    /// whether it did; such an element is not tracked as spring-loaded.
    var openElsewhere: @MainActor (ID) -> Bool = { _ in false }
    /// Shows the change after ``OutlineSpringLoader/opened`` gained or lost elements; `closed`
    /// lists the elements that left, deepest first.
    var show: @MainActor (_ opened: [ID], _ closed: [ID]) -> Void
  }

  /// The elements opened temporarily during the current drag, in the order they opened.
  private(set) var opened: [ID] = []

  private let hooks: Hooks
  /// The latest drop target, kept so a policy change can be applied to it.
  private var target: OutlineDropTarget<ID>?
  /// The element the pending task opens, and the delay it was scheduled with.
  private var candidate: ID?
  private var scheduledDelay: Duration?
  private var task: Task<Void, Never>?

  init(hooks: Hooks) {
    self.hooks = hooks
  }

  deinit { task?.cancel() }

  /// Finishes once the pending open has run or was cancelled, for tests.
  func settled() async { await task?.value }

  /// Follows the drop target: closes elements the target has left and schedules the element it
  /// rests on to open.
  func hover(_ target: OutlineDropTarget<ID>) {
    self.target = target
    guard let delay = hooks.delay() else {
      end()
      self.target = target
      return
    }
    let toClose = hooks.toClose(opened, target.parent)
    if !toClose.isEmpty {
      opened.removeAll { toClose.contains($0) }
      hooks.show([], toClose)
    }

    let candidate = hooks.candidate(target)
    guard candidate != self.candidate || (candidate != nil && scheduledDelay != delay) else {
      return
    }
    cancelPendingOpen()
    self.candidate = candidate
    guard let candidate else { return }
    scheduledDelay = delay
    task = Task { [weak self] in
      try? await Task.sleep(for: delay)
      guard !Task.isCancelled, let self, self.candidate == candidate else { return }
      self.task = nil
      self.candidate = nil
      self.scheduledDelay = nil
      // The setting changed while waiting: start over with the current one.
      guard self.hooks.delay() == delay else {
        self.resync()
        return
      }
      // The host may have emptied or removed the element meanwhile.
      guard self.hooks.canOpen(candidate) else { return }
      guard !self.hooks.openElsewhere(candidate) else { return }
      self.opened.append(candidate)
      self.hooks.show([candidate], [])
    }
  }

  /// Applies a changed setting or tree to the latest drop target.
  func resync() {
    if let target { hover(target) }
  }

  /// Ends spring-loading for the drag: a pending open no longer fires, and what spring-loading
  /// opened closes again.
  func end() {
    target = nil
    cancelPendingOpen()
    guard !opened.isEmpty else { return }
    let toClose = hooks.toClose(opened, nil)
    opened.removeAll()
    hooks.show([], toClose)
  }

  private func cancelPendingOpen() {
    task?.cancel()
    task = nil
    candidate = nil
    scheduledDelay = nil
  }
}
