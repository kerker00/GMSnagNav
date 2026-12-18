# Task: select several rows on iPad like on the Mac, with Command and Shift

Status: **backlog**, not decided · Found: 2026-12-18 · Affects: **0.7.0** (UIKit renderer, multiple
selection) · Kind: behavior change

## Problem

With a multiple selection (`SnagOutline(_:children:selection:)` with a `Set`), the UIKit renderer
sets `allowsMultipleSelection` on the collection view. Every tap then adds the row to the
selection or removes it, as `PlatformDifferences.md` documents: "Tap each row; tapping a selected
row deselects it". Modifier keys are not considered.

Many iPad users work with a keyboard and a trackpad or mouse. For them, and for consistency with
the Mac, the Files app pattern would be expected: a click selects one row, Command-click adds or
removes a row, Shift-click selects the range up to the row. On touch alone, several rows are
picked through the editing mode (`outlineEditing(_:selection:canSelect:)`, Select in the Files
app), which exists since 0.7.0.

The demo's "Multiple Selection" setting shows today's behavior on iPad; without an indicator,
users do not see that a tap now adds to the selection.

## Proposed behavior

| Input on iPad | Today | Proposed |
| --- | --- | --- |
| Tap or click | Adds or removes the row | Selects only this row |
| Command-click | Same as a tap | Adds or removes the row |
| Shift-click | Same as a tap | Selects the range up to the row |
| Touch only, several rows | Tap each row | Select (editing mode) |

iPhone keeps a single row per tap in compact width, where a tap opens the row.

## Open questions

- Does UIKit already evaluate Command and Shift for pointer clicks in a collection view with
  `allowsMultipleSelection`? Check on a device with a keyboard and trackpad first; then only the
  plain tap may need to change.
- How to read the modifier flags of a tap: `UIEvent.modifierFlags` through a gesture recognizer
  delegate that does not cancel touches, or the collection view's own handling.
- Release: a behavior change for hosts with multiple selection on iOS, so a minor release. It
  would fit 0.9.0, where several-row drags are tested, or a later one.
- Hosts that rely on tap-to-toggle on iOS: document the change and the editing mode as the
  touch alternative.
