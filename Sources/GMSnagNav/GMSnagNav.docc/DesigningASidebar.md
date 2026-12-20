# Designing a Sidebar

Build a sidebar around the outline that feels at home on the Mac, iPhone and iPad.

## Overview

``SnagOutline`` takes care of the outline itself: native rows, selection, expansion and drag and
drop. How well the sidebar works also depends on what your app puts around it. The
recommendations below follow Mario Guzmán's
[Mac design guidelines](https://marioaguzman.github.io/design/), which build on Apple's Human
Interface Guidelines. The demo app in the repository follows them and shows each one in use.

### Keep the hierarchy shallow

People find their way through two levels of nesting at a glance. When your data goes deeper,
consider whether part of it belongs in the content column, or in a second list, rather than in
the sidebar. GMSnagNav handles any depth, so this is a decision about your data, not a limit of
the outline.

Group the top level into sections when it holds different kinds of items, like "Favorites" and
"Locations" in the Finder. ``SnagOutline/outlineSections(_:)`` shows top-level elements as section
headers whose entries are not indented, so sections organize the sidebar without adding a
visible level of nesting. Keep the number of sections small, and let people hide the ones they
don't need.

### Keep the selection in sight

When your app selects an item — a new folder, the target of a link, the selection restored at
launch — set the selection binding and nothing else. The outline opens the containers above the
item and scrolls it into view, so people always see what is selected, like "Reveal in Project
Navigator" in Xcode. It leaves the expansion alone for selections people make themselves. Turn
this off with ``SnagOutline/outlineRevealsSelection(_:)`` only if your sidebar must keep exactly
the expansion people chose.

For "Show in Sidebar", use ``SnagOutline/outlineNavigation(_:onCompletion:)`` instead of
assigning the same selection again. It can reveal an already-selected element and optionally
transfer keyboard focus while preserving selection. The host clears search filters and exposes
the sidebar column first; see <doc:OutlineNavigation>.

### Make actions available in more than one place

- **Bottom bar:** On macOS, keep the toolbar above the sidebar for the sidebar toggle and put
  the sidebar's actions — adding, removing, options — into a bar below it, for example with
  `safeAreaBar(edge:alignment:spacing:content:)`. Items in the toolbar above a narrow sidebar
  move into an overflow menu when space runs short.
- **Context menu:** Offer the common actions in ``SnagOutline/outlineContextMenuItems(_:)`` as
  well, so they are at hand where the pointer or finger already is.
- **Menu bar:** Every action in a toolbar or bottom bar should also be a menu command, for
  example "New Folder" in the File menu. Include `SidebarCommands()` for "Show Sidebar" and
  "Hide Sidebar" in the View menu.

### Offer an alternative to dragging

Drag and drop is quick with a pointer or finger, but not everyone can drag. Add a "Move to"
submenu to the context menu, and to the menu bar or the detail view, that lists the possible
destinations. It works with the keyboard and with VoiceOver, and it can use the same validation
as your drop handler.

### Fit the sidebar's width and titles

- Let the sidebar resize between about 225 and 400 points, for example with
  `navigationSplitViewColumnWidth(min:ideal:max:)`.
- Use ``OutlineLabel`` for row titles, so a title that does not fit shows in full in a tooltip.
- Title the window after the current item or section, never after your app.

### Search without surprises

A search field in the sidebar helps when there are many items.
``SnagOutline/outlineSearch(text:isPresented:prompt:matches:title:)`` shows the matches together
with the containers that lead to them in a tree, and one list per level in a compact width with
drill-down, and turns dragging off while searching. Offer a menu command with a shortcut, such as
Shift-Command-F, that shows and hides the field. If you filter the data yourself instead, turn
dragging off while searching — see <doc:DragAndDrop#Turn-off-dragging-while-searching>.

When nothing matches, or the sidebar has no items yet, say so with
``SnagOutline/outlineEmptyContent(_:)`` rather than leaving the sidebar blank — for example with
`ContentUnavailableView.search(text:)`. Keep the actions to add items in the bottom bar and the
context menu; the empty content shows information only.

### Protect containers with content

Deleting a container deletes everything inside it. GMSnagNav never deletes anything itself, so
this is your app's decision, made where you offer the delete action. Either leave the action out
for containers with content:

```swift
.outlineSwipeActions { id in
  library.hasChildren(id)
    ? [] : [.action("Delete", systemImage: "trash", role: .destructive) { library.delete(id) }]
}
```

or, usually friendlier, keep it and ask for confirmation, naming how many items would go with it.
Use the same rule in the swipe actions, the context menu, the bottom bar and the menu bar, so the
user meets it wherever they delete.

## See Also

- <doc:PlatformDifferences>
- <doc:DragAndDrop>
