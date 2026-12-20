# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project
adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.11.1] - 2026-12-20

### Fixed

- On iOS, the icon of an `OutlineLabel` with a subtitle or wrapping lines lines up with the
  title's first line instead of the middle of all lines, as in native lists. This also holds when
  a host's label style adds lines below the title. Size, color and the text column stay as
  before; single-line labels and macOS are unchanged.
- Builds with Xcode 26.6 (Swift 6.3.3) again: its compiler crashed in drop resolution since 0.10.0.
  Released with 0.11.0, recorded here.

## [0.11.0] - 2026-12-20

Sidebar search and actions, from the Setzkit sidebar, so every host gets them.

### Added

- `outlineMultipleSelection(_:)`: on macOS, Command-click and Shift-click select several rows of
  an outline with single selection, while the single selection keeps naming the element whose
  detail is shown. One row selects and opens as before. Context menus, the primary action and
  the delete action receive all selected rows. iOS keeps single selection.
- `outlineDeleteAction(_:)`: Delete, Forward Delete and Command-Delete run the host's action for
  the selected rows while the outline has the keyboard focus, on macOS and with a hardware
  keyboard on iOS. A rename field keeps the keys, and a menu's Command-Delete keeps working in
  other views.
- `OutlineEditingToolbar`: "Select" and "Done" for the editing mode on iOS, and the actions for
  the picked rows as buttons and menus in the bottom bar, like the Files app. Choosing an action,
  also in a submenu such as a destination menu, ends editing.
- `outlineSearch(text:isPresented:prompt:matches:title:)`: a search field whose matches the
  outline shows itself. In a tree, the matches appear with the containers that lead to them,
  expanded, without changing the host's expansion; when the search ends, the selection stays in
  view. macOS shows the field above the outline (Escape closes it, Return selects the first
  match), iOS in the navigation bar. In a compact width with drill-down, each level searches its
  container and everything below it and lists the matches with their origin, which
  `OutlineLabel` shows as its subtitle (`EnvironmentValues.outlineSearchOrigin`). Dragging is
  off while searching. The host shows and hides the field, for example with Shift-Command-F.

## [0.10.0] - 2026-12-20

Large trees. GMSnagNav is now measured with trees of 1,000, 10,000 and 50,000 elements, flat,
deeply nested and in between, and the work those measurements pointed to makes large outlines
much faster to update, expand, select, scroll and drag on both platforms. The README lists the
tested sizes with their times. The public API is unchanged.

### Added

- Signposts for Instruments: GMSnagNav marks its body pass, renderer updates, row diffs and
  snapshots, drag hovers and drop validation, and destination menus as intervals in the
  subsystem `net.grafixmafia.GMSnagNav`, category `Outline`. They cost next to nothing while
  no one records, and let a host see how much of a slow update is the outline's work.

### Fixed

- macOS: expanding an element whose descendants were expanded before no longer crashes on deep
  trees. The outline restored them one level per nested call, and a chain of 10,000 levels
  overflowed the stack.

### Changed

- macOS: the outline expands and collapses many elements as one batch of row updates. Expanding
  all of a tree with about 3,000 folders, or showing it fully expanded, no longer expands each
  folder separately.
- macOS: after an update, only content-sized rows that have a view are measured again. Rows
  outside the visible area are measured when AppKit asks for their height. An update of a list
  with 1,000 content-sized rows no longer measures all of them.
- Dragging many rows: the outline prepares the dragged elements (known, not pinned, top-level,
  in display order) once per drag and snapshot instead of at every pointer position, and builds
  each index path once when sorting them.
- Pinned rows: a drag finds the last pinned position among a parent's children once, with the
  host's current pins, so a drop position no longer scans all siblings.
- iOS: while the pointer hovers over the list, the outline keeps the rows shown until they
  change, and a moving drop indicator reconfigures only the two rows that draw it instead of
  every visible row.
- Expanding or collapsing many elements orders the changes by one walk of the tree instead of
  an index path per element, which cost the square of the depth on deep chains.
- Badges, pins, row sizing, accessories and hierarchy eligibility are asked for when a row needs
  them, not for every element on every update. Each visible row reads its values in its own
  SwiftUI body, so observable host state still updates the row without a new hierarchy; the
  outline updates once more when a value it uses itself, such as a row's sizing or pin, changes.
  An update of 10,000 elements no longer calls these providers 10,000 times each. Drops read the
  host's current pins once per drag.
- iOS: the list's snapshot holds only the rows shown — the roots and the children of expanded
  rows — instead of the whole tree with its collapsed descendants. A structural change of a
  mostly collapsed tree of 50,000 elements no longer builds and applies 50,000 items; expanding
  a row inserts its children.
- Building the tree snapshot, which every update does, takes 40–55 % less time for 10,000
  elements in flat and nested trees, about 20 % less on deep chains: the walk
  updates each level in place and inserts each element with one dictionary access.
- macOS: a structural change with more than 250 row changes stops diffing once it passes that
  limit and reloads the rows, as before, without computing every move first. Reversing 10,000
  siblings no longer searches the level for each of them. Consecutive insertions or removals in
  one parent reach the outline view as one call.
- macOS: a row's Move Up, Move Down and hierarchy actions for assistive technology are worked
  out when they are asked for, instead of for every row that scrolls into view.

### Documentation

- Destination Menus asks for a fast validator: building the items calls it once per container,
  and a view that builds them in its body does so on every update, such as a selection change.
- The README lists the tested tree sizes with their times.

## [0.9.0] - 2026-12-18

Drag sessions and summary previews. Apps learn when the user starts and stops dragging rows and
what happened to the drag, and can show one image for a whole drag. Underneath, every drag now
has one session with a defined start and a single end on both platforms, and work that a drag
or a rename schedules for later is cancelled with what created it.

### Added

- `onOutlineDrag(_:)` with `OutlineDragEvent` and `OutlineDragOutcome`: reports `.began(ids:)`
  when a drag of rows starts and exactly one `.ended(ids:outcome:)` when it ends, with the drop
  performed (move or copy), rejected by the outline, or not dropped. A long press that only
  opens a context menu is no drag; a drag through several drill-down levels is one drag; when
  the outline goes away during a drag, the end is reported just after the SwiftUI update that
  removed it.
- `outlineDragPreview(_:)`: one image for the whole drag, such as "3 Items", instead of an image
  of every row. The view is drawn with the outline's color scheme, locale and layout direction;
  returning `nil` keeps the platform's row images. On iOS the lifted row turns into the summary
  once the finger moves, and rows added during the drag update it.
- Demo app: a Multiple Selection setting, a Summary Drag Preview setting, and a status in the
  sidebar's bottom bar that names what the latest drag did.

### Fixed

- macOS: when a drag leaves the outline, a pending spring-loaded open no longer fires, and
  containers opened during the drag close again, unless the host expanded them. The host's
  cached drop answers are asked again when the drag returns.
- iOS: the outline now notices the end of a drag it started even when no drop session ended
  over it, so it no longer keeps the dragged elements until the next drag.

### Changed

- Work the outline schedules for later — spring-loaded opens, rename restarts, a click's toggle,
  focus returns and pruning picked rows while editing — has one owner per outline and is
  cancelled when the outline goes away. Both renderers share the spring-loading logic.

## [0.8.0] - 2026-12-18

Content keys for row heights. On macOS, content-sized rows are measured again only when what
their content depends on changes, instead of on every update of the view around the outline.
Outlines without a key keep their previous behavior.

### Added

- `outlineRowSizing(contentKey:_:)`: names what the content of content-sized rows depends on.
  On macOS, a row is then measured again only when its key, the column width, the row size, the
  locale or its renaming state changes. The demo uses it for "Show Details".

### Performance

- macOS: content-sized rows with a content key are no longer measured again on every update of
  the view around the outline. Measuring lays out each row off screen; in a host app this cost
  roughly 25–40 ms on the main actor per update for a few dozen rows. Rows without a key keep
  the previous behavior.

## [0.7.0] - 2026-12-18

iPhone navigation: one level at a time in a compact width, like the Files app, with pull to
refresh and an editing mode for the host's actions on several rows. Regular widths and macOS keep
the full tree; existing outlines that use none of the new modifiers are unchanged.

### Added

- `outlineDrillDown(path:level:)` with `OutlineLevel`: in a compact width, such as on iPhone, the
  outline shows one level at a time, like the Files app. A tap on a container pushes a level
  with its children onto a navigation stack of the outline's own; each level gets its title and
  toolbar from the `level` closure. Containers show a disclosure indicator, rows have no
  indentation, and the path binding names the open containers. Selections and navigation
  requests open the levels above their element; dragging a row onto a container opens its level.
  In a regular width and on macOS the outline is unchanged.
- Pull to refresh on iOS and iPadOS: apply SwiftUI's `refreshable(action:)` to the outline, as
  to a `List`. A native refresh control spins until the action returns; pulls during a refresh
  start nothing new, and removing the outline cancels the action's task. Drill-down levels offer
  the outline's action, or their own. macOS ignores the action.
- `outlineEditing(_:selection:canSelect:)`: an editing mode on iOS and iPadOS, like Select in the
  Files app. Rows show selection circles, and taps pick rows, containers included, into a
  selection of their own for the host's actions, such as Delete and Move. The normal selection
  stays and returns when editing ends. Swipe actions, pull to refresh, renaming and the primary
  action pause; context menus and drags act on the picked rows. Picked rows are always visible
  rows: collapsing a container drops the rows below it, and in a drill-down only the level on
  top keeps picked rows. macOS ignores the modifier.
- Demo app: folders open as levels of their own on iPhone, each with a + menu for new items.
  Pulling the list down simulates a reload and shows its time below the outline. Select picks
  rows for Move and Delete in a bottom bar.

## [0.6.0] - 2026-12-04

Rows with details: a subtitle in `OutlineLabel`, content-sized row heights and accessories with
controls of their own. Rows that use none of them keep their native height and behavior.

### Added

- `OutlineLabel(_:subtitle:systemImage:allowsWrapping:)`: an optional subtitle below the title,
  in the same text column, and optional wrapping instead of truncation. Title and subtitle form
  one accessibility element. Existing calls without a subtitle are unchanged.
- `outlineRowSizing(_:)` with `OutlineRowSizing`: `.native` keeps the platform height,
  `.content(minimumHeight:)` measures the row's content and keeps at least the minimum for the
  whole row. On macOS, content rows are measured again when their content, width or row size
  changes.
- `outlineRowAccessory(_:)`: native controls in an area of their own at the trailing edge of a
  row. A click or tap runs only the control's action, without selecting, opening, expanding or
  dragging the row; the controls stay separate accessibility elements.
- Demo app: "Show Details" shows each document's folder and an info button.

## [0.5.2] - 2026-12-02

Align the titles of `OutlineLabel` rows with different symbols. No new public API is introduced.

### Fixed

- `OutlineLabel` puts its icon in a column of fixed width that scales with Dynamic Type, so the
  titles of rows with different symbols, such as `folder` and `doc.text`, start at the same
  position on each level, as in native sidebars (#69).

## [0.5.1] - 2026-11-04

Harden outline updates and interaction lifetimes after the 0.5.0 library review. Fixes include
all twelve original findings and an additional rescued-parent diff case, with maintained
regressions for each. No new public API is introduced.

### Fixed

- Rows moved under a rescued, freshly reinserted collapsed parent no longer remain incorrectly
  visible at their old location after another ancestor is removed.
- Leaving an iOS drop target cancels pending hover work and closes temporary folders while
  preserving host-owned expansion and the source drag session for re-entry.
- Changing spring-loading policy cancels pending openings and restores temporary expansion.
  Re-enabling it over a stationary target schedules a fresh opening; delayed work rechecks policy.
- Pointer-drop proposals report temporary spring-loaded expansion, including redirected targets,
  and invalidate cached validation when temporary folders open or close.
- Reused macOS cells reset SwiftUI row state for a different element while preserving state
  and rename drafts when the same element refreshes.
- iPad forward-arrow navigation skips excluded leaf rows and uses the same focusability rules
  as vertical navigation and native focus, including RTL hierarchy entry.
- iPad sibling shortcut titles follow live host-locale changes without replacing registered
  command objects.
- Return on macOS starts inline renaming only for a visible selected row; collapsing a target
  also prevents an already queued rename restart.
- Queued macOS rename restarts are cancelled when the outline disappears or the target,
  selection, permission or rename configuration no longer matches.
- An old rename editor may commit its draft without clearing a newer rename session or taking
  its focus, including repeated sessions for the same element.
- Deep outline diffs use iterative traversal and reuse loaded-ancestry results instead of
  overflowing the debug stack or repeatedly walking long ancestor chains.
- Automatic selection reveal cancels obsolete expansion and scrolling after a newer selection,
  disabled revealing, target removal or outline detachment.
- Sibling keyboard and VoiceOver moves recheck live source pinning and the destination's
  pinned prefix before performing, including changes since the last render.

## [0.5.0] - 2026-11-03

Organize outline items with pinned rows, reusable Move-to/Copy-to destination menus, and
keyboard and VoiceOver commands for moving between hierarchy levels.

### Added

- `OutlineActions` generates reusable hierarchical Move-to and Copy-to menus from live host
  data. `OutlineMenuItems` displays the same entries in a SwiftUI menu outside the outline,
  including an iPhone detail without a mounted sidebar. Explicit actions revalidate all sources,
  pins, destinations and requested operations and report their result without partial transfers.
- `outlineHierarchyMovable(keyboardShortcuts:_:)` adds Command-Option-Forward/Backward and
  localized VoiceOver actions to move one row into its previous sibling container or out after
  its parent. The exact move uses the existing drop callbacks, preserves selection and reveals
  the moved row after the host update. Section and pin boundaries remain protected.
- Demo: shared Move-to/Copy-to menus in sidebar and detail, with the same host mutation adapter;
  hierarchy movement is enabled outside search.
- `outlinePinned(_:)` protects fixed rows at the beginning of each sibling list. Pinned rows
  cannot be dragged or reordered with the keyboard or VoiceOver; insertions before or between
  them land after the pinned span. Copying and host redirects use the same rules, and the host
  validates adjusted destinations before performing changes.
- Demo: "Pin Leading Rows" pins the first root and its first child, with pin icons and matching
  protection in the host's move menus.

### Fixed

- A further structural update cancels a scheduled hierarchy reveal even when the moved row
  still has the expected parent. Ordinary updates with unchanged structure retain the reveal.
- Hierarchy action availability reuses the displayed tree instead of rebuilding live host trees
  per row. Disabled hierarchy behavior does not query the action source; execution still
  validates against the current host model.
- On macOS, the sidebar's accessibility name and sibling-movement action names follow an
  explicit host locale override, consistently with destination menus and hierarchy actions.
- Submenus without any enabled actions are disabled instead of opening an unusable branch.

## [0.4.1] - 2026-10-08

Fixes for selection, section headers, context menus, badges and keyboard navigation, mostly on
macOS, and better VoiceOver support on macOS 27.

### Fixed

- On macOS, dot, progress and symbol badges stay visible on a selected row. Their tint used to
  vanish on the accent-colored selection, such as a blue unread dot on a blue row; they now take
  the row's high-contrast foreground there.
- On macOS, the badge of a section header no longer moves when the pointer rests on the header.
  The header keeps room for AppKit's show/hide button at all times.
- On macOS, badges in plain outlines keep a distance from the outline's trailing edge.
- On macOS, badges and section headers scale with large and small sidebar rows, like the rows'
  text.
- Clicking a row that can't be selected, such as a section header or an unselectable folder,
  no longer clears the selection on macOS. The arrow keys still skip such rows.
- Collapsing a folder on macOS keeps its selected elements in the selection binding, as on iOS,
  instead of clearing the selection and closing the detail view. Their rows appear selected
  again when the folder opens.
- Clicking a section header on macOS collapses or expands it once. AppKit toggles group rows
  on its own, and the outline used to toggle them a second time, undoing the click.
- On macOS, `outlineContextMenuItems(_:)` now shows a native menu. It opens anywhere in a row,
  including its indentation and the space beside a short title, outlines the row it applies to
  like the Finder, and no longer ends with an empty separator. A right-click beside a row's
  title used to open the menu for empty space instead.
- On macOS, the SwiftUI menu of `outlineContextMenu(_:)` opens across the whole width of a row's
  content. A right-click in a row's indentation no longer opens the menu for empty space.
- The primary action and context menus no longer receive selected identifiers that the data
  no longer contains. A removed element stays selected, as documented, but actions such as
  Command-O used to pass it along with the remaining selection.
- On macOS, Return restarts a rename whose text field never got the focus once the row has been
  shown without the field, instead of after a fixed 50 ms delay that a busy main thread could
  outlast.
- On macOS, resting the pointer on a badge shows its description as a tooltip again. The badge
  ignored the pointer, so its `help` text never appeared.
- On iOS and iPadOS, the SwiftUI menu of `outlineContextMenu(_:)` opens on a long press anywhere
  in a row, and the row can be dragged from there. A long press beside a short title used to
  select the row instead.
- On macOS, the forward arrow enters the first child of an expanded container, and the
  backward arrow returns to the parent of a collapsed row, on every macOS version. macOS 27
  left the selection on the container. Rows that can't be selected are not entered.
- On macOS, VoiceOver names a sidebar-style outline "Sidebar", and reads a row's title and
  badge as text directly in its cell, without an unnamed group around them. On macOS 27 the
  outline had no name and the titles and badges had no role. Like the text of native sidebar
  rows, they are static text whose text is their value; UI tests match it there instead of in
  the label.
- Demo: the detail view shows names changed in the sidebar, deleting the selected item or its
  folder ends the selection, clearing the search reveals the selection, folder counts match the
  search results, a long location no longer shifts the detail form, and Return dismisses alerts.

## [0.4.0] - 2026-10-08

Keyboard navigation and right-to-left layout improvements, host-owned row badges,
accessible sibling reordering and explicit reveal and keyboard-focus requests.

### Added

- `outlineNavigation(_:onCompletion:)` accepts repeatable reveal and keyboard-focus requests
  without changing selection. It reports missing or filtered elements, unavailable outlines
  and focus failures; the demo's "Show in Sidebar" clears search and reveals the current item.

- `outlineReorderable(_:)` enables Command-Option-Up/Down on macOS and iPad and localized
  VoiceOver actions to move one element among its siblings through the existing drop callbacks.
  Boundaries, protected rows, active renaming and rejected proposals leave the model unchanged.

- `outlineBadge(_:)` and `OutlineBadge` for counts, short text, status symbols, dots and progress
  at the trailing edge of rows and section headers on both platforms. Observable host-status
  changes update the display without changing selection or expansion.
- Command-O and Command-Down run the primary action on macOS without starting inline renaming.
- Hardware-keyboard navigation on iPad: up/down focus with selection following selectable
  rows, forward/backward arrows to expand, collapse and navigate the hierarchy, Return to activate
  and Space to toggle containers. Unselectable headers remain outside the selection.
- Regression tests for keyboard commands, section toggling, inline renaming and focus restoration,
  plus accessibility checks in the demo UI tests.

### Fixed

- iOS updates with unchanged hierarchy and expansion refresh visible content without applying
  another hierarchical snapshot, including badge-only changes.
- Clicking a macOS outline row takes keyboard focus from the detail view; refreshing hosted
  rows preserves it for arrow-key navigation and primary-action shortcuts. Inline editors and
  controls retain their focus.
- macOS primary-action shortcuts also work when hosted SwiftUI row content owns the focus;
  text editors and interactive controls retain their shortcuts.
- `outlineCompactNavigation` changes columns only in compact layouts, as documented. Selecting
  an item in a side-by-side layout leaves the preferred split-view column unchanged.
- iOS selection eligibility queries no longer toggle unselectable containers; a deliberate tap
  handles expansion instead, so moving keyboard focus cannot unexpectedly open or close folders.
- iOS disclosure chevrons and horizontal keyboard commands follow right-to-left layout.
- `OutlineLabel` exposes its title once to accessibility and hides its decorative icon.
- Hosted iOS rows receive the host's layout direction and Dynamic Type size. Built-in labels,
  renamable text and section titles wrap at accessibility text sizes.
- The rename-restart regression test waits for the binding change instead of a polling deadline,
  avoiding false failures when native rendering occupies the main actor in CI.

## [0.3.0] - 2026-10-04

The outline reveals what the app selects, and renaming and section headers work properly on iOS
and iPadOS.

### Added

- `outlineRevealsSelection(_:)`: when the app selects an element — after adding it, from a link,
  or restored at launch — the outline expands the collapsed containers above it, adding them to
  the expansion binding, and scrolls it into view. Selections the user makes are left alone.

### Changed

- Revealing the app's selection is on by default. Pass `false` to `outlineRevealsSelection(_:)`
  to keep the expansion exactly as the user left it.

### Fixed

- Renaming in place on iOS and iPadOS starts with the whole name selected, so typing replaces it.
  UIKit dropped the selection when the text field became first responder and put the cursor at
  the end.
- Section headers on iOS and iPadOS open their context menu when pressed anywhere in the row, not
  only on the title.
- Return starts renaming again after a rename got stuck — for example after moving rows on the Mac,
  when the text field had not received the focus. A row that goes away while being renamed now
  keeps the typed name and ends renaming, and the text field asks for the focus once more if its
  first request got lost.

## [0.2.0] - 2026-10-04

Sidebars that feel at home on macOS: sections, renaming in place, type select, copying by
dragging with the Option key, and empty states. Everything is opt-in; existing outlines behave as
before.

### Added

- `OutlineDropProposal.isCopyRequested`, set on macOS while the user holds the Option key during a
  drag. Accept such drops with `.copy` to copy elements as in the Finder; the default validation
  still moves.
- `outlineEmptyContent(_:)` to show content such as a `ContentUnavailableView` while the outline
  has no elements. It lets clicks and drops through, so dropping onto the root level and the
  context menu for empty space keep working.
- `outlineTypeSelect(_:)` to select a row by typing the start of its text on macOS, as in the
  Finder. Rows that cannot be selected are skipped.
- `outlineSections(_:)` to show top-level elements as section headers, like "Favorites" in the
  Finder's sidebar: group rows on macOS and bold headings on iOS, never selected, collapsible
  through the expansion binding, and draggable when `outlineDraggable(_:)` allows it.
- `outlineRenaming(_:canRename:onRename:)` to rename elements in a text field within their row,
  started through a binding and, on macOS, with Return as in the Finder: while it is on, Return
  renames a single selected row instead of running the primary action, which stays on
  double-click. `OutlineLabel` and section headers turn into the text field by themselves;
  `OutlineRenamableText` does the same in custom rows.

## [0.1.1] - 2026-10-02

### Added

- A privacy manifest (`PrivacyInfo.xcprivacy`) declaring the package's `UserDefaults` access
  (reason `CA92.1`), so apps that embed GMSnagNav pass App Store privacy validation.

## [0.1.0] - 2026-10-01

The first release: a native, drag-and-drop capable outline for SwiftUI on macOS, iOS and iPadOS.
It requires macOS 26 or iOS 26 and Swift 6.2.

### Added

- `SnagOutline`, a SwiftUI view for nested outlines of the host's own data, with single, multiple
  or no selection and an optional expansion binding. Children are read through a key path or a
  closure. It renders natively on both platforms: with an `NSOutlineView` in source-list style on
  macOS, and with a `UICollectionView` list on iOS and iPadOS. Data changes are applied as
  animated inserts, removals and moves that keep expansion and selection.
- `OutlineLabel`, a `Label` for rows whose truncated title shows in full in a tooltip on macOS,
  like native sidebar rows.
- `outlineSelectable(_:)` to make elements non-selectable; clicking such a container toggles it.
- `outlinePrimaryAction(_:)` for double-click or Return on macOS and tap on iOS, where the tap
  selects the row first.
- `outlineContextMenu(_:)` for the pressed element, the selection, or — on macOS — empty space,
  with free SwiftUI content. On iOS its menu appears first; the row can be dragged out of it.
- `outlineContextMenuItems(_:)` with `OutlineMenuItem` (actions, submenus, dividers) for a native
  context menu on both platforms. On iOS it shares the long press with dragging, like the Files
  app: moving the finger drags the row, holding it still opens the menu.
- `outlineSwipeActions(edge:allowsFullSwipe:_:)` for actions that appear when swiping a row on
  iOS and iPadOS, such as deleting it.
- `outlineStyle(_:)` with `SnagOutlineStyle` (automatic, sidebar, plain) and
  `outlineIndentation(_:)`.
- `outlineAppKitConfiguration(_:)` on macOS to customize the underlying `NSOutlineView`.
- `outlineDraggable(_:)` and `onOutlineDrop(validate:perform:)` for moving elements by drag and
  drop onto elements, between rows and into the root, with in-process drags that need no
  `Codable` identifiers. On iOS, a gap between rows inserts after the row above it, so items
  moved to the bottom of an expanded folder stay in it, and the empty space below the rows
  appends to the root level.
- Spring-loaded folders while dragging: collapsed elements open after a short delay — on macOS
  the system's spring-loading delay — and close again when the pointer or finger leaves, without
  changing the expansion binding. Respects `springLoadingBehavior(_:)`.
- `outlineCompactNavigation(selection:column:)` to open the detail of a collapsed
  `NavigationSplitView` — such as on iPhone — from an outline's selection.
- Drag-and-drop vocabulary: `OutlineDropTarget`, `OutlineDropOperation`, `OutlineDropResult` and
  `OutlineDropProposal`, including detection of drops into a dragged element's own subtree and
  insertion indices adjusted for the removal of dragged siblings. Dragged identifiers are
  normalized to top-level elements, so a descendant dragged along with its ancestor is left out.
  The host's validation is asked once per position during a drag.
- `onOutlineDuplicateIDs(_:)` to learn about identifiers that occur more than once. Only their
  first occurrence is shown; repeats are logged, and without a handler they stop at an assertion
  in debug builds.
- English and German texts for what VoiceOver reads on iOS. They follow the host app's language.
- `SnagNavDemo`, a multiplatform demo app in `Examples/`.

[Unreleased]: https://github.com/kerker00/GMSnagNav/compare/0.11.1...HEAD
[0.11.1]: https://github.com/kerker00/GMSnagNav/compare/0.11.0...0.11.1
[0.11.0]: https://github.com/kerker00/GMSnagNav/compare/0.10.0...0.11.0
[0.10.0]: https://github.com/kerker00/GMSnagNav/compare/0.9.0...0.10.0
[0.9.0]: https://github.com/kerker00/GMSnagNav/compare/0.8.0...0.9.0
[0.8.0]: https://github.com/kerker00/GMSnagNav/compare/0.7.0...0.8.0
[0.7.0]: https://github.com/kerker00/GMSnagNav/compare/0.6.0...0.7.0
[0.6.0]: https://github.com/kerker00/GMSnagNav/compare/0.5.2...0.6.0
[0.5.2]: https://github.com/kerker00/GMSnagNav/compare/0.5.1...0.5.2
[0.5.1]: https://github.com/kerker00/GMSnagNav/compare/0.5.0...0.5.1
[0.5.0]: https://github.com/kerker00/GMSnagNav/compare/0.4.1...0.5.0
[0.4.1]: https://github.com/kerker00/GMSnagNav/compare/0.4.0...0.4.1
[0.4.0]: https://github.com/kerker00/GMSnagNav/compare/0.3.0...0.4.0
[0.3.0]: https://github.com/kerker00/GMSnagNav/releases/tag/0.3.0
[0.2.0]: https://github.com/kerker00/GMSnagNav/releases/tag/0.2.0
[0.1.1]: https://github.com/kerker00/GMSnagNav/releases/tag/0.1.1
[0.1.0]: https://github.com/kerker00/GMSnagNav/releases/tag/0.1.0
