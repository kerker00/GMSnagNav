# Task: stop re-measuring every content-sized row on every update (macOS)

Status: **done** in 0.7.1 (`outlineRowSizing(contentKey:_:)`; lazy measuring not needed for now) · Found: 2026-12-11 · Affects: **0.6.0** (AppKit renderer) · Kind: performance

## Problem

`OutlineCoordinator.update(with:locale:layoutDirection:)` calls `remeasureContentRows()` on
every SwiftUI update of the outline
([AppKitOutlineRenderer.swift](../../Sources/GMSnagNav/AppKit/AppKitOutlineRenderer.swift),
`update` and `remeasureContentRows`). For every row of the outline view, not only the visible
ones, it throws away the cached height and measures the content again through the sizing
hosting view (`measure(_:width:style:)` → `NSHostingView.fittingSize`).

This happens whenever the host re-renders the view that contains the `SnagOutline`, even when
nothing in the outline changed: tree, elements, width and text size are the same, and every
height comes out unchanged.

## Evidence

In Setzkit (macOS 27.2.1, Apple M2, release build), the file tree is a `SnagOutline` with
`.outlineRowSizing { … .content(…) }`. While a document opens, the window's state changes and
SwiftUI updates the sidebar. A `sample` profile of switching documents shows on the main thread:

```
AppKitOutlineRenderer.updateNSView(_:context:)           AppKitOutlineRenderer.swift:54
  OutlineCoordinator.update(with:locale:layoutDirection:) AppKitOutlineRenderer.swift:197
    OutlineCoordinator.remeasureContentRows()             AppKitOutlineRenderer.swift:871
      OutlineCoordinator.contentHeight(of:minimum:in:)    AppKitOutlineRenderer.swift:825
        OutlineCoordinator.measure(_:width:style:)        AppKitOutlineRenderer.swift:846
          NSView systemLayoutSizeFittingSize … NSHostingView.intrinsicContentSize
```

That is about **17–28 samples, roughly 25–40 ms, per update**, for a tree of a few dozen rows.
A document switch triggers several updates, and each one delays the host's work on the main
actor by that much. The cost grows with the number of rows.

## Why it re-measures

The row content is an `AnyView` from the host's row builder. It cannot be compared, so the
coordinator cannot tell whether a row's content changed and re-measures everything to be safe.
The doc comment of `outlineRowSizing` promises that "heights are measured again when the
content, the width or the text size changes". Keep that promise, but without measuring when
none of them changed.

## Proposed direction (to decide in the implementing PR)

1. **Measure only what can have changed.** Width and row size style are already part of the
   cache key (`contentHeights[id] = (width, style, height)`). Content changes are what is
   missing:
   - If the element is `Equatable`, remember the element each height was measured for, and
     drop the cached height only when the element differs. An overload or a constrained
     extension can provide this without changing the generic requirements of `SnagOutline`.
   - Otherwise, offer an optional key, for example
     `.outlineRowSizing(_:contentKey:)` with `(Element) -> AnyHashable`. The host returns
     what its row content depends on, and the cache is invalidated when the key changes.
   - Without either, keep today's behaviour, so existing hosts stay correct.
2. **Measure lazily.** Measure only rows that are visible, or that AppKit asks about in
   `outlineView(_:heightOfRowByItem:)`, instead of every row from `0..<numberOfRows`.
3. **Skip no-op updates.** If tree, appearance, sizing and environment (locale, layout
   direction, text size) are unchanged, `update` can return after the cheap bookkeeping.

## Acceptance

- Re-rendering the host with an unchanged tree measures no row: verify with a counting test
  hook in the sizing path, or with a performance test.
- Changing one element's content (for example its subtitle) re-measures that row only, and its
  height follows.
- Changing the column width or the text size still re-measures and re-lays out the affected rows.
- Existing tests stay green on macOS. Check the iOS renderer for the same pattern; it is out of
  scope unless it shows the same cost.
- CHANGELOG entry under "Unreleased", Performance.

## Consumer note

Setzkit pins GMSnagNav `exact: "0.6.0"`. It picks this up only through a new release and a pin
update in Setzkit. Nothing in Setzkit can work around it, because the re-measure runs inside
the coordinator on every `updateNSView`.
