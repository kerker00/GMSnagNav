import Foundation

/// What happened to a drag from the outline when it ended.
enum OutlineDragOutcome: Hashable, Sendable {
  /// The host performed the drop in this outline, moving or copying the elements.
  case performed(OutlineDropOperation)
  /// The drag was released over this outline where the drop was not allowed, or the host's
  /// performer declined it.
  case rejected
  /// The drag was released where nothing accepted it, or the user cancelled it. The platforms
  /// report both the same way.
  case notDropped
}

/// A drag from the outline that ended: what it carried and what happened to it.
struct OutlineDragEnd<ID: Hashable & Sendable>: Hashable, Sendable {
  let ids: [ID]
  let outcome: OutlineDragOutcome
}

/// Tracks the drag from one outline, so every drag that began ends exactly once.
///
/// The renderers report what the platform tells them, and the tracker turns it into one session:
/// prepared, begun, then ended with an outcome. Several reports of the same end, such as from
/// every drill-down level the drag passed through, end it once. A session that never ended is
/// ended, as not dropped, before the next one starts.
@MainActor
final class OutlineDragTracker<ID: Hashable & Sendable> {
  private struct Session {
    var ids: [ID]
    var hasBegun = false
    /// Set once the drop was performed or the host's performer declined it.
    var dropResult: OutlineDragOutcome?
    /// The destination whose latest proposal forbade the drop, while the drag is over it.
    var forbiddingDestination: ObjectIdentifier?
  }

  private var session: Session?

  /// The elements of the current drag, prepared or begun, in order; empty without one.
  var ids: [ID] { session?.ids ?? [] }

  /// Whether a drag has begun and not ended yet.
  var isActive: Bool { session?.hasBegun == true }

  /// Records what a drag would carry. This is not its start: SwiftUI prepares a drag as soon as a
  /// long press begins, also when the press only opens a context menu.
  ///
  /// - Returns: The end of an earlier drag that began but never ended, which ends now.
  @discardableResult func prepare(_ ids: [ID]) -> OutlineDragEnd<ID>? {
    let stale = end()
    session = Session(ids: ids)
    return stale
  }

  /// Adds elements to the current drag, such as rows tapped while dragging on iOS.
  func add(_ ids: [ID]) {
    guard var session else { return }
    session.ids.append(contentsOf: ids.filter { !session.ids.contains($0) })
    self.session = session
  }

  /// Starts the prepared drag.
  ///
  /// - Returns: The dragged elements the first time; `nil` if nothing is prepared, the drag
  ///   carries nothing, or it began already.
  @discardableResult func begin() -> [ID]? {
    guard var session, !session.hasBegun, !session.ids.isEmpty else { return nil }
    session.hasBegun = true
    self.session = session
    return session.ids
  }

  /// Records the host's answer when the user dropped in this outline.
  func recordDrop(performed: Bool, operation: OutlineDropOperation) {
    guard session?.hasBegun == true else { return }
    session?.dropResult = performed ? .performed(operation) : .rejected
  }

  /// Records whether the latest proposal of `destination` allows the drop.
  func recordProposal(allowed: Bool, at destination: ObjectIdentifier) {
    guard session?.hasBegun == true else { return }
    if !allowed {
      session?.forbiddingDestination = destination
    } else if session?.forbiddingDestination == destination {
      session?.forbiddingDestination = nil
    }
  }

  /// Records that the drag left `destination`; a forbidden proposal there no longer counts.
  func recordExit(from destination: ObjectIdentifier) {
    if session?.forbiddingDestination == destination { session?.forbiddingDestination = nil }
  }

  /// Ends the current drag.
  ///
  /// - Returns: Its elements and outcome, once for a drag that began; `nil` for a further end of
  ///   the same drag, or for a drag that was prepared but never began.
  @discardableResult func end() -> OutlineDragEnd<ID>? {
    guard let session else { return nil }
    self.session = nil
    guard session.hasBegun else { return nil }
    let outcome =
      session.dropResult ?? (session.forbiddingDestination != nil ? .rejected : .notDropped)
    return OutlineDragEnd(ids: session.ids, outcome: outcome)
  }
}

/// The drag in progress, shared by the levels of a drill-down stack: a container that opens
/// while the user drags pushes a level whose list must accept the rows dragged from the level
/// below.
@MainActor
final class OutlineDragContext<ID: Hashable & Sendable> {
  /// The private type that marks rows dragged from this outline.
  ///
  /// Unique per outline, so drops can recognize their own drags synchronously. Visible only
  /// within this process, it needs no declaration in the app's Info.plist and never leaves the
  /// app.
  let rowType = "io.github.kerker00.gmsnagnav.outline-row.\(UUID().uuidString)"
  /// The drag in progress: its elements, whether it began, and how it ends.
  let tracker = OutlineDragTracker<ID>()
}
