# Design analysis: drag sessions, previews and lifecycle callbacks (0.9.0)

Status: **decided, not started** · Written: 2026-12-18 · Base: `main` at `f64f058` (0.7.0)
· Review register: ARCH-001, ARCH-002

0.9.0 is planned to add host-defined drag previews and drag-session lifecycle callbacks. The
review register asks for one thing first: the drag must have an explicit begin, an explicit
end and one owner for everything it creates (ARCH-002). Before the package adds public hooks,
it should be able to promise *exactly one end notification for every drag that began*. This
document records how dragging works today, where that promise cannot be kept yet, and the
decisions needed before implementation.

## How a drag works today

### macOS (`AppKitOutlineRenderer`)

| Step | Where | State created or cleared |
| --- | --- | --- |
| Begin | `outlineView(_:pasteboardWriterForItem:)`, once per dragged row | A random token per row in `draggedIDsByToken`; the token travels on the pasteboard in a private type. No callback marks the session itself as begun. |
| Hover | `outlineView(_:validateDrop:proposedItem:proposedChildIndex:)` | Spring-loading candidate, timer task and `springLoaded` expansion; `dropCache` answers. |
| Leave the outline | — | Nothing. `NSOutlineView` stops calling `validateDrop`; no exit hook exists. |
| Drop | `outlineView(_:acceptDrop:item:childIndex:)` | Resolves again and calls the host's performer. |
| End | `outlineView(_:draggingSession:endedAt:operation:)` → `endDrag()` | Clears tokens and cache, closes spring-loaded rows. The `operation` tells whether something accepted the drop. |

The source end is reliable on macOS: AppKit calls `endedAt` once per session, also when the drop
is cancelled or lands outside the outline.

**Gap (confirmed by tests, 2026-12-18):** nothing ends hover work when the pointer leaves the
outline. A spring-loading timer that is pending at that moment still fires and opens a folder
after the pointer has gone, and opened folders stay open until the session ends. This is the
macOS counterpart of BUG-010, which was fixed on iOS in 0.5.1. The tests
`leavingTheOutlineCancelsAPendingOpen` and `leavingTheOutlineClosesSpringLoadedElements` record
it as a known issue until 0.9.0 fixes it.

### iOS and iPadOS (`UIKitOutlineCoordinator`)

| Step | Where | State created or cleared |
| --- | --- | --- |
| Begin (native rows) | `collectionView(_:itemsForBeginning:at:)` → `beginDrag(from:)` | `currentDragIDs` in the shared `OutlineDragContext` (shared by drill-down levels since 0.7.0); one item provider with the outline's private type. |
| Begin (SwiftUI context menu rows) | SwiftUI `.onDrag` in `RowDrag` → `beginDrag(from:)` | Same state. Used only when the host supplies a SwiftUI `contextMenu`, because the collection view's own drag would take the long press from that menu. |
| Add rows | `collectionView(_:itemsForAddingTo:at:point:)` | Appends to `currentDragIDs`. |
| Hover, enter, exit | `dropSessionDidUpdate`, `dropSessionDidEnter`, `dropSessionDidExit` | Pending target, row frames, indicator, cache, spring-loading. Exit ends hover work (BUG-010). |
| Drop | `performDropWith` | Calls the host's performer. |
| End | `collectionView(_:dropSessionDidEnd:)` | Clears `currentDragIDs`, hover state and spring-loading. |

The end on iOS is the end of the **drop** session as this collection view sees it, not of the
**drag** that the outline started. The drag delegate's own `dragSessionWillBegin` and
`dragSessionDidEnd` are not implemented. Consequences:

- A drag that ends where no outline view takes part may leave the drag state behind until the
  next drag starts.
- The SwiftUI `.onDrag` path has **no end signal at all**: SwiftUI reports neither the drag's
  start as a session nor its end.
- With drill-down levels, several collection views see the same drag. Each clears the shared
  state on its own end; nothing guarantees that the end is reported once.

### Previews today

Both platforms show the native snapshot of the dragged row. AppKit builds one image per dragged
row from the row view; UIKit lifts the cell and stacks several items with a count badge. The
package customizes neither.

## What 0.9.0 needs underneath (ARCH-002)

1. **One session object per drag**, created where the drag begins and owned by the outline
   (shared by drill-down levels): the dragged identifiers in order, the source operation and
   copy state, a generation, and whether the end was reported.
2. **Hover state per destination**, separate from the session: pending target, row frames,
   drop cache, indicator and spring-loading. Leaving a destination ends its hover state only;
   the session continues and can enter again.
3. **One end per session**, idempotent: on macOS from `endedAt`; on iOS from the drag
   delegate's `dragSessionDidEnd` for native rows, with the drop end as a fallback. A second end
   for the same session does nothing.
4. **The outcome comes from the session**: performed by the host in this outline (move or
   copy), rejected by this outline, or not dropped (see D4).
5. **Deferred effects have owners (ARCH-001)**: the spring-loading timer belongs to the hover
   state and is cancelled with it; nothing scheduled by a drag runs after its session or hover
   state has ended. The same rule covers rename restarts and reveals (D6).

## Decisions (owner, 2026-12-18)

**D1 — Scope.** 0.9.0 ships both: host-defined drag previews and lifecycle callbacks. If
previews turn out large, they may move to their own minor release.

**D2 — One summary preview per drag.** The host draws a single image for the whole drag from
the dragged identifiers, for example "3 files":
`outlineDragPreview { ids in … }`. When the host returns `nil`, the native per-row snapshots
stay. Platform notes:
- macOS: set the first dragging item's image to the summary and hide the others in
  `draggingSession(_:willBeginAt:forItems:)`; check the stacking formation looks right.
- iOS: the lift preview stays native per cell; the preview *during* the drag is the summary on
  the first item, the other items get an empty preview. The system's count badge stays.
- Items added to a running drag on iOS (`itemsForAddingTo`) need the summary rebuilt or kept;
  to settle in the prototype.

**D3 — One callback with an event enum.** `onOutlineDrag { event in … }` with
`.began(ids)` and `.ended(ids, outcome)`. Exactly one `.ended` for every `.began`.

**D4 — Fine-grained outcomes.** The owner asked to tell more outcomes apart than "dropped" or
"not dropped". What the platforms report:

| Outcome | macOS | iOS |
| --- | --- | --- |
| Performed here (move or copy) | `acceptDrop` returned true; `endedAt` operation | `performDropWith` ran; `dragSessionDidEnd` operation |
| Rejected by the target (released over this outline where the drop was not allowed, or the host's performer declined) | Last `validateDrop` answer was none, or `acceptDrop` returned false | `.forbidden`, or the performer declined |
| Not dropped (released where nothing accepts, or cancelled by the user) | operation none | `.cancel` |

Neither platform distinguishes a cancel (Escape, lifting the finger away) from a release where
nothing accepts: both report the same empty operation. Proposed outcome enum:
`.performed(operation)`, `.rejected`, `.notDropped`. The prototype verifies each row; if a
further distinction turns out reliable, it is added then, as the enum can grow.

**D5 — SwiftUI context menus on iOS.** Prototype a UIKit drag interaction on hosted rows in
place of `.onDrag`. If it shares the long press with SwiftUI's menu, lifecycle callbacks work
everywhere; otherwise they are not supported on those rows, and the documentation says so.

**D6 — All of ARCH-001 in 0.9.0.** Not only drag effects (spring-loading timer, drop cache,
hover clean-up) but also the rename restart and reveal/scroll effects get an owner, a
generation and cancellation, on both platforms.

**D7 — macOS hover exit.** Confirm the suspected gap with a test first, then fix it in 0.9.0 as
part of the hover state. Confirmed on 2026-12-18 (see above).

## Order

1. Tests that pin today's behavior, including the suspected macOS hover gap (D7).
2. Prototypes: hosted-row drag interaction on iOS (D5) and summary previews on both platforms
   (D2), in the demo only.
3. Owned deferred effects (ARCH-001, D6): drag, rename restart, reveal.
4. Session and hover-state model on both platforms, without public API; all existing drag tests
   stay green.
5. Lifecycle callback (D3, D4), with tests for exactly one end per begin: performed, rejected,
   not dropped, drill-down levels, detach during a drag.
6. Summary previews (D2), with native fallback.
7. Demo, DocC (drag and drop article), changelog, review register (ARCH-001 and ARCH-002
   resolved).
