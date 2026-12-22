# Task: host-defined outline colors

Status: **planned** · Proposed: 2026-12-22 · Kind: feature (additive API) · Platforms: macOS 26, iOS/iPadOS 26 and 27, same behavior

## Goal

A host app can give the outline its own colors, so the sidebar can follow the host's theme
instead of the platform's. Without colors, nothing changes: the outline keeps the platform
look, including the translucent source list on macOS and the glass sidebar on iOS 26.

The first consumer is a Markdown editor whose editor themes (light and dark variants) should
optionally extend to the sidebar. Its themes carry workbench colors such as sidebar background,
list selection and foreground, so the host has concrete values for every role below.

## Proposed API

```swift
public struct OutlineColors: Hashable, Sendable {
  /// `nil` keeps the platform's background (source list, glass).
  public var background: Color?
  public var text: Color?
  public var secondaryText: Color?
  /// Background of selected rows; `unfocusedSelection` when the outline is not key/first responder.
  public var selection: Color?
  public var unfocusedSelection: Color?
  public var selectedText: Color?
  /// Symbols, disclosure triangles, drop targets, checkmarks in the editing mode, search marks.
  public var accent: Color?
  public var separator: Color?
}

extension SnagOutline {
  public func outlineColors(_ colors: OutlineColors) -> Self
}
```

- Every role is optional. A missing role keeps the platform value, so a host can set only
  accent and selection ("accents only") and leave the background translucent.
- Light and dark: the host passes the colors for the current color scheme; the outline
  re-applies them when the environment's color scheme changes. Dynamic colors work as well.
- `OutlineLabel` text and icons follow `text`, `secondaryText` and `accent` unless the host's
  row content sets its own style.

## What the colors must reach

- Rows in all states: normal, selected (focused and unfocused), pinned, disabled, badges,
  subtitles, row accessories.
- Drag and drop: drop target highlight, spring-loading highlight, insertion indicator.
- Search: matched text and the search field area the outline owns.
- iPhone drill-down: the background of every level; the navigation bar stays system-owned,
  but its tint follows `accent`.
- iOS editing mode: selection checkmarks and the `OutlineEditingToolbar` tint.

## Platform notes

- **macOS:** with a `background`, the `NSOutlineView` stops drawing the source-list vibrancy and
  draws the color; selection through an own `NSTableRowView` subclass (emphasized and
  unemphasized). Without `background`, keep `.sourceList` and only tint selection/accent.
- **iOS/iPadOS:** `UICollectionView.backgroundColor`, per-state `UIBackgroundConfiguration` in the
  cells' configuration update handler, `tintColor` for accent. Keep the glass sidebar when
  `background` is `nil`.
- **Accessibility:** "Increase Contrast" and "Reduce Transparency" must stay readable. If a
  host's selection/text pair falls below a 4.5:1 contrast ratio, fall back to the platform's
  selection colors for that pair and log it in debug builds. VoiceOver output is unchanged.

## Acceptance

- Demo app: a color picker panel with presets (platform, accents only, full light theme, full
  dark theme) on macOS, iPad and iPhone.
- Snapshot tests per platform for the four presets in light and dark, focused and unfocused,
  with selection, pinned row, drop target and search match visible.
- Unit tests: missing roles keep platform values; color-scheme change re-applies colors;
  contrast fallback.
- No behavior change and no visual change for hosts that do not call `outlineColors`.

## Not in scope

Fonts and row metrics (already covered by `OutlineLabel` and `outlineRowSizing`), menus and
context menus (system-owned), and the host's toolbar or window chrome.
