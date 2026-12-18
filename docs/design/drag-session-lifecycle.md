# Design analysis: drag sessions, previews and lifecycle callbacks (0.9.0)

Status: **implemented in 0.9.0** · Written: 2026-12-18 · Base: `main` at `f64f058` (0.7.0)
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

**Gap (confirmed by tests and fixed, 2026-12-18):** nothing ended hover work when the pointer leaves the
outline. A spring-loading timer that is pending at that moment still fires and opens a folder
after the pointer has gone, and opened folders stay open until the session ends. This is the
macOS counterpart of BUG-010, which was fixed on iOS in 0.5.1. The tests
`leavingTheOutlineCancelsAPendingOpen` and `leavingTheOutlineClosesSpringLoadedElements` first
recorded it as a known issue. `SnagOutlineView` now overrides `draggingExited(_:)`, and the
coordinator's `dragExited()` ends the hover work while the drag goes on.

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
- The SwiftUI `.onDrag` path has **no end signal of its own**: SwiftUI reports neither the
  drag's start as a session nor its end (before iOS 27). The prototype showed that the drop
  side's end arrives instead (D5). SwiftUI also asks for the drag's items as soon as the long
  press opens the menu, before anything is dragged, so `beginDrag(from:)` is no start signal.
- With drill-down levels, several collection views see the same drag. Each clears the shared
  state on its own end; nothing guarantees that the end is reported once.

### Previews today

Both platforms show the native snapshot of the dragged row. AppKit builds one image per dragged
row from the row view; UIKit lifts the cell and stacks several items with a count badge. The
package customizes neither.

## What 0.9.0 needs underneath (ARCH-002)

1. **One session object per drag**, owned by the outline (shared by drill-down levels): the
   dragged identifiers in order, the source operation and copy state, a generation, and whether
   the end was reported. On macOS it starts when AppKit begins the dragging session. On iOS it
   starts when the drag first enters the outline (`dropSessionDidEnter`), which a drag from
   the outline does at once; `beginDrag(from:)` only records the identifiers, because SwiftUI
   calls it for a long press that merely opens the menu (D5).
2. **Hover state per destination**, separate from the session: pending target, row frames,
   drop cache, indicator and spring-loading. Leaving a destination ends its hover state only;
   the session continues and can enter again.
3. **One end per session**, idempotent: on macOS from `endedAt`; on iOS from
   `dropSessionDidEnd`, which the prototype showed for every drag of a SwiftUI-menu row, and for
   native rows also from the drag delegate's `dragSessionDidEnd`, whichever comes first. A
   second end for the same session does nothing.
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
stay. A prototype on 2026-12-18 rendered a SwiftUI summary with `ImageRenderer` and was
approved by the owner on a Mac and a physical iPad, including its animations:
- macOS: in `outlineView(_:draggingSession:willBeginAt:forItems:)`, set the formation to
  `.none`, give the first dragging item the summary at the pointer with
  `setDraggingFrame(_:contents:)`, and hide the others with an empty `imageComponentsProvider`.
- iOS: the lift shows the native cell, then the drag morphs into the summary set as the first
  item's `previewProvider`. Items added during the drag (`itemsForAddingTo`) get an empty
  preview, and the first item's provider is replaced so the summary shows the new count.

Checked by the owner on 2026-12-18 with the implementation: a drag of several rows on macOS,
rows with a native menu on a physical iPad, including rows added during the drag, and rows with
a SwiftUI menu. Those drag through `.onDrag`, whose `preview` SwiftUI takes with the row, before
any drag; the outline therefore asks the host for the summary whenever such a row is shown. A
first version built the preview lazily and fell back to a copy of the row when the host had
none; with that copy, dragging several rows failed on the iPad. Without a summary these rows now
use plain `.onDrag`, as before.

**D3 — One callback with an event enum.** `onOutlineDrag { event in … }` with
`.began(ids)` and `.ended(ids, outcome)`. Exactly one `.ended` for every `.began`.

**D4 — Fine-grained outcomes.** The owner asked to tell more outcomes apart than "dropped" or
"not dropped". What the platforms report:

| Outcome | macOS | iOS |
| --- | --- | --- |
| Performed here (move or copy) | `acceptDrop` returned true; `endedAt` operation | `performDropWith` ran and the performer returned true |
| Rejected by the target (released over this outline where the drop was not allowed, or the host's performer declined) | Last `validateDrop` answer was none, or `acceptDrop` returned false | Last proposal was forbidden, or the performer declined |
| Not dropped (released where nothing accepts, or cancelled by the user) | operation none | The drop session ended without a drop |

Neither platform distinguishes a cancel (Escape, lifting the finger away) from a release where
nothing accepts: both report the same empty operation. Proposed outcome enum:
`.performed(operation)`, `.rejected`, `.notDropped`. The prototype verifies each row; if a
further distinction turns out reliable, it is added then, as the enum can grow.

**D5 — SwiftUI context menus on iOS: resolved without changing how rows drag.** The first plan
was to replace `.onDrag` with a UIKit drag interaction. A prototype on 2026-12-18 logged the
signals instead, on a physical iPad Pro (11-inch) with iOS 26.7.4, with the demo switched to a
SwiftUI menu. Results, over eight drags in two runs:
- Every drag was followed by exactly one `dropSessionDidEnd`: after a drop in the list, after
  leaving and re-entering it, and after release over the detail column, where nothing accepts.
- `beginDrag(from:)` ran within 0.15 s of the menu appearing, before any movement. It cannot
  report the start; the first `dropSessionDidEnter` does, as it comes only with a real drag.
- iOS 27 adds `onDragSessionUpdated`, which reports drag phases in SwiftUI. It is not used: the
  package supports iOS 26, and callbacks must behave the same there (see the rule below).

So both menu kinds take start and end from the drop side, and hosted rows keep `.onDrag`.

**Platform rule (owner, 2026-12-18).** GMSnagNav supports iOS 26 and macOS 26, so everything a
host can observe behaves the same on every supported version. A newer system API may simplify
the implementation only where older versions get the same behavior another way.

**D6 — All of ARCH-001 in 0.9.0.** Not only drag effects (spring-loading timer, drop cache,
hover clean-up) but also the rename restart and reveal/scroll effects get an owner, a
generation and cancellation, on both platforms.

**D7 — macOS hover exit.** Confirm the suspected gap with a test first, then fix it in 0.9.0 as
part of the hover state. Confirmed and fixed on 2026-12-18, ahead of the hover-state model at
the owner's request (see above).

## Deferred effects today (ARCH-001 inventory, 2026-12-18)

ARCH-001 asks every effect that runs later than the call that caused it for an owner, a
generation or token, cancellation on detach, removed targets, policy changes and superseding
intent, and a settlement hook so tests can wait for it deterministically. Effects found in
`Sources`, by how far they meet that:

**Owned drivers (meet it).** Each is a small `@MainActor` class with a task, a token or request
identity, `cancel()` and `settled()`; `detach()` cancels them on both platforms.

| Effect | Type | Platforms |
| --- | --- | --- |
| Automatic reveal of a host selection | `OutlineSelectionReveal` (`Reveal.swift`) | both |
| Navigation requests | `OutlineNavigationDriver` (`Navigation.swift`) | both |
| Reveal after keyboard hierarchy moves | `OutlineHierarchyReveal` (`HierarchyMovement.swift`) | both |
| Pull to refresh | `OutlineRefresh` (generation counter) | iOS |

**Owned by the coordinator, ad hoc (mostly meet it).**

| Effect | Where | Gap |
| --- | --- | --- |
| Rename restart after Return | `renameRestartTask`, `pendingRenameRestart` token, `renameRestartSettled()`; `OutlineRenameOwnership` generation | AppKit only; works and is well tested, but lives as loose coordinator state rather than a driver like the others. |
| Spring-loading timer | `springLoadTask`, candidate check, `springLoadingSettled()` | The same logic twice, in the AppKit and the UIKit coordinator. Belongs to the hover state of ARCH-002 (step 4). |

**Bare tasks (do not meet it).** A `Task` or main-queue block without an owner object, settlement
hook or cancellation on detach:

| Effect | Where | Risk |
| --- | --- | --- |
| Toggle of an unselectable container after the double-click interval | AppKit `pendingToggle` | Cancelled by a double-click and on detach, with `pendingToggleSettled()`; loose coordinator state only. |
| Taking the keyboard focus back after renaming | AppKit and UIKit `takeFocusBack()` | Not cancelled on detach; guards make a late run harmless, but untestable without waiting. |
| Pruning the editing selection | UIKit `pruneEditingSelection()` | Not cancelled on detach; writes only if the selection is unchanged; its test polled with up to 100 yields. |

**Left to SwiftUI or harmless.** The rename field's `.task` that asks for focus again after
100 ms is cancelled by SwiftUI when the field disappears. The iOS `selectAll()` main-queue
block and `WindowSizeClassReader`'s main-queue report hold no state that can go stale. The
drill-down stack's `.onChange` writes run synchronously. None needs a change.

**Plan for step 3.** Do not rewrite the owned drivers. Bring the rest to the same standard:
1. One shared spring-loading owner for both renderers, replacing the duplicated code; it becomes
   the timer of the hover state in step 4. Done: `OutlineSpringLoader` (`SpringLoader.swift`).
2. Rename restart moves into a driver type of its own, like navigation and hierarchy reveal.
   Done: `OutlineRenameRestart` (`Renaming.swift`).
3. The bare tasks get an owner that cancels them on detach and offers `settled()`, so tests
   wait for them instead of sleeping. Done: `OutlineDeferredEffects` (`DeferredEffects.swift`)
   owns the toggle, both focus returns and the editing prune; no renderer starts a bare task.
4. Tests for each: detach, a superseding effect, a removed target, and settlement.

## Step 4 plan: session and hover state (2026-12-18)

No public API yet; step 5 builds the callback on top of this.

**Drag state today.** macOS keeps `draggedIDsByToken`, `dropCache`, the spring loader and the
`isSpringLoading` flag in the coordinator; `endDrag()` and `dragExited()` clear them; nothing marks
the start. iOS keeps the dragged identifiers in `OutlineDragContext.ids`, shared by drill-down
levels, and per collection view `pendingTarget`, `dragRowFrames`, `dropIndicator`, `dropCache`
and the spring loader; every level's `dropSessionDidEnd` clears the shared identifiers, with
nothing that makes the end happen once.

**1. A session tracker, one per outline.** `OutlineDragTracker<ID>` in a new `DragSession.swift`,
moved together with `OutlineDragContext`, which owns it on iOS so all levels share it; the AppKit
coordinator owns its own. It holds the current session: identifiers in order, a token, whether it
has begun, and what happened to it (performed with move or copy, rejected, or nothing). Its
transitions:
- `prepare(ids)`: records what a drag would carry (iOS `beginDrag`, then `add` from
  `itemsForAddingTo`; macOS `draggingSession(_:willBeginAt:forItems:)`, right before `begin`). Not a start: SwiftUI prepares when a long press only opens the menu.
- `begin()`: starts the prepared session once (macOS `draggingSession(_:willBeginAt:forItems:)`;
  iOS the first `dropSessionDidEnter` of any level, or `dragSessionWillBegin` for native rows).
- `recordDrop(performed:operation:)`: from `acceptDrop` and `performDropWith`.
  `recordProposal(allowed:at:)` and `recordExit(from:)`: a release over a destination whose
  latest proposal forbade the drop ends as rejected; leaving it, or an allowed proposal there,
  forgets that.
- `end()`: ends a begun session exactly once and returns its identifiers and outcome; further
  calls for the same session do nothing (macOS `endedAt`; iOS `dropSessionDidEnd` of every level
  and `dragSessionDidEnd`, whichever comes first).
- A `prepare` or `begin` while an earlier session has not ended ends that one first, as not
  dropped, so no session is left without an end.
- Only this outline's own drags count: on iOS a drop session must be local and carry the
  outline's row type, as `draggedIDs(in:)` checks today; drags from other apps passing over the
  outline never end or start a session.

**2. Hover state per destination.** One teardown per platform for what hovering creates, called
on exit and on end: macOS `dropCache` and the spring loader (`dragExited()` already does this);
iOS `pendingTarget`, `dragRowFrames`, `dropIndicator`, `dropCache` and the spring loader, today
repeated in `dropSessionDidExit` and `dropSessionDidEnd`. The tracker's identifiers no longer
live in the hover code.

**3. Detach.** Detaching a drill-down level keeps the shared session running; the drag goes on in
the other levels. Detaching the outline that owns the tracker (macOS, or iOS without levels) ends
a begun session as not dropped.

**4. Tests.** Tracker unit tests for every transition above, including a second end, a stale
session, a foreign session and the levels. Coordinator tests through the native delegate methods
where they can be called; `NSDraggingSession` has no public initializer, so macOS begin and end
are also reachable through coordinator methods. The known issue
`endingTheDragItStartedForgetsTheDraggedElements` becomes a regular test.

## Order

1. Tests that pin today's behavior, including the suspected macOS hover gap (D7). Done.
2. Prototypes, not committed: drag signals of SwiftUI-menu rows on iOS (D5) and summary
   previews on both platforms (D2), both done 2026-12-18.
3. Owned deferred effects (ARCH-001, D6): drag, rename restart, reveal. Done 2026-12-18.
4. Session and hover-state model on both platforms, without public API; all existing drag tests
   stay green. Done.
5. Lifecycle callback (D3, D4), with tests for exactly one end per begin: performed, rejected,
   not dropped, drill-down levels, detach during a drag. Done: `onOutlineDrag(_:)`.
6. Summary previews (D2), with native fallback. Done: `outlineDragPreview(_:)`.
7. Demo, DocC (drag and drop article), changelog, review register (ARCH-001 and ARCH-002
   resolved). Done.
