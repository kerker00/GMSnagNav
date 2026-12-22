<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/icon-dark.png">
    <img src="docs/images/icon-light.png" width="128" height="128" alt="GMSnagNav icon">
  </picture>
</p>

<h1 align="center">GMSnagNav</h1>

<p align="center">
  A nested, drag-and-drop capable outline for SwiftUI — native on macOS, iOS and iPadOS.
</p>

> **What does SnagNav mean?** It stands for *snag navigation*: reliable, hands-on navigation through nested content, with selection, expansion, and drag and drop built in.

<p align="center">
  <a href="https://github.com/kerker00/GMSnagNav/actions/workflows/ci.yml?query=event%3Apull_request"><img src="https://github.com/kerker00/GMSnagNav/actions/workflows/ci.yml/badge.svg?event=pull_request" alt="CI"></a>
  <a href="https://github.com/kerker00/GMSnagNav/actions/workflows/coverage-badge.yml"><img src="https://img.shields.io/endpoint?url=https%3A%2F%2Fraw.githubusercontent.com%2Fkerker00%2FGMSnagNav%2Fbadges%2Fcoverage.json" alt="Coverage"></a>
  <a href="https://swiftpackageindex.com/kerker00/GMSnagNav"><img src="https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fkerker00%2FGMSnagNav%2Fbadge%3Ftype%3Dswift-versions" alt="Swift versions"></a>
  <a href="https://swiftpackageindex.com/kerker00/GMSnagNav"><img src="https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fkerker00%2FGMSnagNav%2Fbadge%3Ftype%3Dplatforms" alt="Platforms"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/kerker00/GMSnagNav" alt="License"></a>
</p>

## Screenshots

The 0.4.0 demo with row badges, status controls and Show in Sidebar.

| Appearance | macOS | iPad |
|---|---|---|
| Light | ![GMSnagNav 0.4.0 on macOS in light appearance](docs/images/macos-light-0.4.0.png) | ![GMSnagNav 0.4.0 on iPad in light appearance](docs/images/ipad-light-0.4.0.png) |
| Dark | ![GMSnagNav 0.4.0 on macOS in dark appearance](docs/images/macos-dark-0.4.0.png) | ![GMSnagNav 0.4.0 on iPad in dark appearance](docs/images/ipad-dark-0.4.0.png) |

## Why

SwiftUI's `List` can show a tree *or* reorder a flat list, but not both reliably: moving items
between levels of a hierarchy is where it breaks down, especially on macOS. GMSnagNav gives you
one SwiftUI API for arbitrarily deep trees with selection, expansion and real drag and drop:

- **macOS:** backed by a native `NSOutlineView` — system drop indicators, keyboard navigation,
  source-list styling and VoiceOver behave like in Finder or Mail.
- **iOS / iPadOS:** backed by a native `UICollectionView` list — the system's drag-and-drop
  interactions, drop indicators between rows and spring-loaded folders, like in the Files app.

## Design principles

- **You own your data.** Pass your own `Identifiable` values and a children key path, like
  `OutlineGroup`. The package keeps no second source of truth.
- **You decide what a drop means.** GMSnagNav reports *what* was dropped and *where*
  (onto an item, between rows, or the root). Your code validates and performs the move — whether
  your model is Core Data, SwiftData, the file system or plain values.
- **No dependencies.** Pure Swift, SwiftUI and the platform UI frameworks.
- **Explicit options, no magic.** Multi-selection, context menus, primary actions and
  drag-and-drop are opt-in modifiers.

## Features

- Arbitrarily deep trees with single, multiple or no selection and an optional expansion binding
- Drag and drop onto items, between rows and into the root, with host-side validation and
  redirection
- Spring-loaded expansion while dragging
- Drag-session events with the outcome of each drag, and one summary image for a whole drag
- Keyboard navigation with the arrow keys on macOS and with a hardware keyboard on iPad
- Reordering siblings without dragging: Command-Option-Up/Down and VoiceOver actions
- Moving between hierarchy levels: Command-Option-Forward/Backward and VoiceOver actions
- Reusable host-validated Move-to/Copy-to destination menus, including outside the sidebar
- Pinned rows that protect a fixed prefix at the root or inside containers
- Row badges for counts, short text, status symbols, dots and progress
- Row subtitles, content-sized row heights and trailing accessories such as an info button
- VoiceOver support and right-to-left layouts on both platforms
- Context menus, swipe actions, primary action (double-click / Return / tap) and non-selectable
  rows
- Section headers, like "Favorites" in the Finder's sidebar
- Renaming in place, started with Return on macOS as in the Finder
- Copying with the Option key while dragging on macOS
- Type select on macOS and empty-state content for empty outlines and searches
- Revealing what the app selects: collapsed containers open and the row scrolls into view
- Explicit reveal and keyboard-focus requests, including an already-selected element
- Incremental, animated updates when your data changes
- Navigation of collapsed split views, such as on iPhone, from the selection
- One level at a time on iPhone, like the Files app, with a title and toolbar per level
- Pull to refresh on iOS and iPadOS through SwiftUI's `refreshable` action
- An editing mode on iOS and iPadOS that picks several rows for your own actions
- Demo app for macOS and iOS

## Requirements

- macOS 26 or iOS / iPadOS 26
- Swift 6.2 or later (Xcode 26 or later)

## Installation

Add the package with Swift Package Manager:

```swift
dependencies: [
    .package(url: "https://github.com/kerker00/GMSnagNav.git", from: "0.11.1")
]
```

## Usage

Show your own values with a children key path — `nil` marks a leaf, an array (possibly empty) a
container. Selection and expansion are sets of your identifiers:

```swift
import GMSnagNav
import SwiftUI

struct Item: Identifiable {
  let id: UUID
  var name: String
  var children: [Item]?
}

struct Sidebar: View {
  var library: Library
  @State private var selection: Set<Item.ID> = []
  @State private var expansion: Set<Item.ID> = []

  var body: some View {
    SnagOutline(
      library.roots, children: \.children, selection: $selection, expansion: $expansion
    ) { item in
      Label(item.name, systemImage: item.children == nil ? "doc" : "folder")
    }
    .outlineContextMenuItems { ids in
      ids.isEmpty
        ? []
        : [.action("Delete", systemImage: "trash", role: .destructive) { library.delete(ids) }]
    }
    .outlineDraggable()
    .onOutlineDrop { proposal in
      proposal.isDroppingIntoOwnSubtree ? .reject : .accept(.move)
    } perform: { proposal, _ in
      library.move(
        proposal.draggedIDs, into: proposal.target.parent,
        at: proposal.insertionIndexAfterRemoval)
    }
  }
}
```

`Library` stands for your own model; its `move` returns whether the move succeeded.

GMSnagNav never changes your data. When the user drops, `perform` receives the dragged
identifiers — only top-level ones, in display order — and the target: a parent (`nil` for the
root level) and, for drops between rows, the insertion index. `insertionIndexAfterRemoval` is
that index adjusted for removing the dragged items first, or `nil` for a drop onto an item, where
you typically append. After your model changes, the outline animates the rows to their new
place.

Identifiers must be unique across the whole tree. The demo app's
[`Library`](Examples/SnagNavDemo/SnagNavDemo/Model/Library.swift) shows a complete model with
validation and moves.

## Demo app

[`Examples/SnagNavDemo`](Examples/SnagNavDemo) is a multiplatform app for macOS and iOS that shows
how to add GMSnagNav with Swift Package Manager and how to use each feature. It grows with the
package.

The screenshots above come from the demo app. `Scripts/readme-screenshots.sh` takes them again on
macOS and an iPad simulator, in light and dark appearance.

## Documentation

The [documentation](https://swiftpackageindex.com/kerker00/GMSnagNav/documentation/gmsnagnav) on the Swift Package Index covers the whole API; in Xcode, build it
with **Product > Build Documentation**. Start with these articles:

- [Drag and Drop](https://swiftpackageindex.com/kerker00/GMSnagNav/documentation/gmsnagnav/draganddrop) — reading proposals, validating, redirecting and performing
  drops.
- [Platform Differences](https://swiftpackageindex.com/kerker00/GMSnagNav/documentation/gmsnagnav/platformdifferences) — where macOS and iOS behave differently,
  following the conventions of each platform.
- [Designing a Sidebar](https://swiftpackageindex.com/kerker00/GMSnagNav/documentation/gmsnagnav/designingasidebar) — recommendations for the app around the
  outline, after Mario Guzmán's Mac design guidelines.

## Badges and status

Keep your row content and add a host-owned accessory:

```swift
SnagOutline(items, children: \.children, selection: $selection) { item in
  OutlineLabel(item.name, systemImage: item.systemImage)
}
.outlineBadge { item in item.children.map { .count($0.count) } }
```

`OutlineBadge` also supports short text, status symbols, dots and progress. Values follow layout
direction, support accessibility descriptions and update with observable host state. See
[Badges and status](Sources/GMSnagNav/GMSnagNav.docc/BadgesAndStatus.md).

## Row details and accessories

Add a subtitle, give such rows the height they need and put controls next to them:

```swift
SnagOutline(files, children: \.children, selection: $selection) { file in
  OutlineLabel(file.name, subtitle: file.folderName, systemImage: "doc")
}
.outlineRowSizing { file in file.folderName == nil ? .native : .content(minimumHeight: 44) }
.outlineRowAccessory { file in
  Button("Show Info", systemImage: "info.circle") { info = file.id }.labelStyle(.iconOnly)
}
```

Native rows keep their height. A click or tap on an accessory runs only its own action. On
macOS, `.outlineRowSizing(contentKey:_:)` names what a row's content depends on, so rows are
measured again only when that changes. See
[Row details and accessories](Sources/GMSnagNav/GMSnagNav.docc/RowDetails.md).

## iPhone navigation

In a compact width, show one level at a time, like the Files app, and let the user pick rows for
your actions:

```swift
SnagOutline(library.roots, children: \.children, selection: $selection) { item in
  OutlineLabel(item.name, systemImage: item.systemImage)
}
.outlineDrillDown(path: $openFolders) { level in
  level.navigationTitle(level.element.name)
}
.outlineEditing(isEditing, selection: $picked)
.refreshable { await library.reload() }
```

Regular widths and macOS keep the full tree. See
[Platform Differences](Sources/GMSnagNav/GMSnagNav.docc/PlatformDifferences.md).

## Reordering without dragging

Apply `.outlineReorderable()` alongside `.onOutlineDrop(validate:perform:)` to offer
Command-Option-Up/Down on macOS and iPad, plus VoiceOver actions on eligible rows. Each action
moves one element by one position among its siblings using the existing drop validator and
performer. Selection stays with the element. Disable reordering for filtered or sorted views
whose order differs from the model:

```swift
.outlineReorderable { _ in !isSearching }
```

See [Drag and drop](Sources/GMSnagNav/GMSnagNav.docc/DragAndDrop.md) for boundaries, redirects
and host-owned execution.

## Destination menus and hierarchy movement

`OutlineActions` reads live host data and reuses the drop validator and performer to generate
hierarchical Move-to/Copy-to menus. Use `.onOutlineDrop(actions)` in the outline, and display
`actions.destinationItems(...)` in its context menu or through `OutlineMenuItems` in a normal
SwiftUI menu. No mounted outline is needed for a detail menu. Copy actions must be explicitly
accepted as copies; stale sources or destinations cannot turn into partial or different actions.
See [Destination menus](Sources/GMSnagNav/GMSnagNav.docc/DestinationMenus.md).

Apply `.outlineHierarchyMovable { _ in !isSearching }` for Command-Option-Forward/Backward and
VoiceOver actions. A row moves into its immediate previous sibling container or directly after
its parent. Selection stays with the row and the outline reveals it after the host update.
Use `keyboardShortcuts: false` to retain your own keyboard bindings. See
[Hierarchy movement](Sources/GMSnagNav/GMSnagNav.docc/HierarchyMovement.md) for section/pin
boundaries, RTL, editor focus and validation.

## Pinned rows

Keep fixed entries first in your data and apply `.outlinePinned { $0.isFixed }`. Pinned rows
cannot be dragged or reordered, and insertions before or between them land after the pinned
span. The host validates the adjusted destination; selection and expansion work as usual.
The demo's **Pin Leading Rows** option shows this at the root and inside Work. See
[Drag and drop](Sources/GMSnagNav/GMSnagNav.docc/DragAndDrop.md#pinned-rows) for redirects,
copies and host-owned move actions.

## Show an element in the sidebar

Keep a request in state and bind it to the outline:

```swift
@State private var navigation: OutlineNavigationRequest<Item.ID>?

// Apply directly to SnagOutline:
.outlineNavigation($navigation) { request, result in
  // Handle .elementNotFound, .outlineUnavailable or .focusUnavailable as needed.
}

// From a button or other host action:
navigation = .reveal(item.id, focus: true)
// Or transfer keyboard focus without expanding or scrolling:
navigation = .focus()
```

Reveal opens ancestors and scrolls without changing selection, even when automatic selection
reveal is disabled. Each new request runs once and clears its binding before completion.
The host controls its own search filters, if it does not use `outlineSearch`, and split-view
visibility. See
[Explicit navigation](Sources/GMSnagNav/GMSnagNav.docc/OutlineNavigation.md).

## Roadmap

The latest published release is [0.11.1](https://github.com/kerker00/GMSnagNav/releases/tag/0.11.1).
It adds a search field whose matches the outline shows itself, in the tree and on every level of
the iPhone navigation; Command- and Shift-click selection beside the shown element on macOS; a
delete key action; and a ready-made Select toolbar for the iOS editing mode. The previous
release, 0.10.0, measured trees of up to 50,000 elements and made large outlines faster. See the
[changelog](CHANGELOG.md#0110---2026-12-20).

Upcoming milestones are proposed scope, not release dates or guarantees. Features may move
between milestones as integration and measurements reveal needs.

| Milestone | Status | Scope |
| --- | --- | --- |
| **0.5.0** | Released | Pinned rows, shared hierarchical Move-to/Copy-to menus, and keyboard/VoiceOver hierarchy movement. |
| **0.5.1** | Released | Reliability fixes for deep-tree updates, rename/reveal ownership, pinned actions, native row reuse, spring loading and iPad keyboard behavior. |
| **0.5.2** | Released | `OutlineLabel` titles line up across symbols of different widths, in a fixed icon column that scales with Dynamic Type. |
| **0.6.0** | Released | Rows with details: `OutlineLabel` subtitles, content-sized row heights, and row accessories whose controls act without selecting or dragging the row. |
| **0.7.0** | Released | iPhone navigation: one level at a time in a compact width, like the Files app, with a title and toolbar per level; an iOS editing mode that picks several rows for host actions such as Delete and Move, driven by the host's editing state; pull to refresh on iOS and iPadOS through SwiftUI's `refreshable` action, with the host performing the reload; and dragging rows into deeper levels. |
| **0.8.0** | Released | Content keys for row heights: on macOS, content-sized rows are measured again only when what their content depends on changes, instead of on every update of the surrounding view. |
| **0.9.0** | Released | Drag sessions and summary previews: `onOutlineDrag(_:)` reports the start and exactly one end of every drag with its outcome, and `outlineDragPreview(_:)` shows one image for a whole drag, with the platform's row images as fallback. |
| **0.10.0** | Released | Large trees: benchmarks with 1,000, 10,000 and 50,000 elements in four shapes, optimizations where they showed a need, signposts for Instruments, and the tested sizes with their times. |
| **0.11.0** | Released | Sidebar search and actions: `outlineSearch` with matches in the tree and per drill-down level, `outlineMultipleSelection` beside the shown element on macOS, `outlineDeleteAction` for Delete and Command-Delete, and `OutlineEditingToolbar` for the iOS editing mode. |
| **0.11.1** | Released | `OutlineLabel` icons line up with the title in multi-line rows on iOS; builds with Xcode 26.6 again. |
| **0.11.x** | Next planned | Proven host integration: two host apps move their outlines to the current release, with checks of rapid model changes, failed performers, undo and deleted selections in real use; VoiceOver, large text and keyboard workflows verified on devices. Fixes they need ship as patch releases. |
| **0.12.x** | Planned | API review for 1.0: documented callback isolation and reentrancy, caching and invalidation, failure results, tested size limits, host examples for atomic moves, undo and error reporting, a support matrix and migration guidance. |
| **0.13.0** | Proposed | Host-defined outline colors: `outlineColors(_:)` with optional background, text, selection, accent and separator roles, so a host can extend its theme to the sidebar; without colors the platform look stays. Additive; see [the task](docs/tasks/outline-colors.md). |
| **1.0.0** | Readiness goal | A stable public API, documented platform behavior and limits, verified accessibility and keyboard workflows, and a proven host integration. |
| **After 1.0** | Planned | Transfers between views and apps, including incoming and outgoing host-defined payloads, as an additive release. Host-owned asynchronous loading, if the benchmarks show a need. |

The [review register](Review.md) records the fixes shipped in 0.5.1 and the remaining
architecture, accessibility and integration work for these milestones. 1.0 rests on evidence
from real apps and measurements rather than on more features, so transfers between views and
apps (ARCH-004) follow after 1.0, as an addition that does not change the existing API.

### Tested tree sizes

0.10 measures trees of 1,000, 10,000 and 50,000 elements, mostly collapsed and fully expanded,
in four shapes; [the report](docs/benchmarks/0.10-baseline.md) has every number. Times on a
MacBook Air (M2), release build, for one SwiftUI update of the outline:

| Tree | 10,000 elements | 50,000 elements |
|---|---:|---:|
| Folders, mostly collapsed: update, select, insert | 7–22 ms | 53–62 ms |
| Folders, fully expanded: update, select, insert | 80–103 ms | 0.42–0.45 s |
| Expand all, collapse all | 53–87 ms | 0.2–0.48 s |
| Flat list of siblings: update, select, insert, reverse | 58–77 ms | 0.33–0.45 s |
| Hover during a drag of 1,000 elements | under 40 ms | under 55 ms |

The 50,000 numbers were measured before the last optimizations of 0.10, which lowered the
10,000 numbers by up to half. Chains of 10,000 nested levels work, but an update of a fully
expanded chain takes 0.12–0.17 s and selecting 1,000 of its rows about 1.2 s. On iPad the outline
was measured in the simulator only; checks on devices follow. Loading, persistence, undo and
domain-specific actions remain owned by the host app.

1.0 means committing to compatibility of the public API; it does not require every roadmap
feature to ship. Deferred features can follow as additive releases. Any necessary incompatible
changes before 1.0 will be documented with migration guidance.

## Contributing

Bug reports, ideas and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md) for how to
build, test and format the code, and the [Code of Conduct](CODE_OF_CONDUCT.md).

## Acknowledgements

GMSnagNav is written from scratch. These projects shaped its design with their ideas and lessons
learned — thank you to their authors:

- [Sameesunkaria/OutlineView](https://github.com/Sameesunkaria/OutlineView) — `OutlineGroup`-style
  API and drop redirection.
- [ChimeHQ/Outline](https://github.com/ChimeHQ/Outline) — expansion and selection as sets of IDs,
  hosting SwiftUI rows in `NSOutlineView`.
- [dnadoba/Tree](https://github.com/dnadoba/Tree) — tree diffing with move inference.
- [umputun/agterm](https://github.com/umputun/agterm) — a production `NSOutlineView` sidebar with
  spring-loaded drags and UI-tested drag and drop.
- [shufflingB/swiftui-macos-tree-list-demo](https://github.com/shufflingB/swiftui-macos-tree-list-demo)
  — a careful study of the limits of pure-SwiftUI tree lists.
- [revblaze/SimpleSidebar](https://github.com/revblaze/SimpleSidebar) — minimal native sidebar setup.

## License

GMSnagNav is available under the MIT license. See [LICENSE](LICENSE) for details.
