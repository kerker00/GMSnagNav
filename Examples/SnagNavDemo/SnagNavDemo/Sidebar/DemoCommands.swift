import SwiftUI

/// The sidebar's actions, published to the menu bar while its window is active.
struct SidebarActions {
  let newSection: () -> Void
  let newFolder: () -> Void
  let newDocument: () -> Void
  /// Deletes the selected items, or `nil` while nothing is selected.
  let deleteSelection: (() -> Void)?
  /// Shows or hides the search field.
  let toggleSearch: () -> Void
  let expandAll: () -> Void
  let collapseAll: () -> Void
  let pinsLeadingRows: Binding<Bool>
}

extension FocusedValues {
  @Entry var sidebarActions: SidebarActions?
}

/// Menu bar commands for everything the sidebar offers in its bars and menus, since every toolbar
/// and bottom bar item should also be available as a menu command.
struct DemoCommands: Commands {
  @FocusedValue(\.sidebarActions) private var actions
  @AppStorage("foldersSelectable") private var foldersSelectable = true
  @AppStorage("outlineStyle") private var style = DemoOutlineStyle.automatic
  @AppStorage("indentationStep") private var indentationStep = IndentationStep.regular
  @AppStorage("showsBadges") private var showsBadges = true
  @AppStorage("showsDetails") private var showsDetails = false
  @AppStorage("largeRows") private var largeRows = false
  @AppStorage("multipleSelection") private var multipleSelection = false
  @AppStorage("summaryDragPreview") private var summaryDragPreview = true

  var body: some Commands {
    // "Show Sidebar" and "Hide Sidebar" in the View menu.
    SidebarCommands()

    CommandGroup(after: .newItem) {
      Button("New Section") { actions?.newSection() }
        .disabled(actions == nil)
      Button("New Folder") { actions?.newFolder() }
        .keyboardShortcut("n", modifiers: [.command, .shift])
        .disabled(actions == nil)
      Button("New Document") { actions?.newDocument() }
        .keyboardShortcut("n", modifiers: [.command, .option])
        .disabled(actions == nil)
    }

    CommandGroup(after: .pasteboard) {
      // No Command-Delete here: in the name field it deletes to the start of the line. The
      // outline's `outlineDeleteAction` handles Delete and Command-Delete while it has the focus.
      Button("Delete") { actions?.deleteSelection?() }
        .disabled(actions?.deleteSelection == nil)
    }

    CommandGroup(after: .textEditing) {
      Button("Search Library") { actions?.toggleSearch() }
        .keyboardShortcut("f", modifiers: [.command, .shift])
        .disabled(actions == nil)
    }

    CommandGroup(after: .sidebar) {
      Button("Expand All") { actions?.expandAll() }
        .disabled(actions == nil)
      Button("Collapse All") { actions?.collapseAll() }
        .disabled(actions == nil)
      Divider()
      Toggle("Folders Are Selectable", isOn: $foldersSelectable)
      Toggle("Show Badges", isOn: $showsBadges)
      Toggle("Show Details", isOn: $showsDetails)
      Toggle("Pin Leading Rows", isOn: actions?.pinsLeadingRows ?? .constant(false))
        .disabled(actions == nil)
      Toggle("Multiple Selection", isOn: $multipleSelection)
      Toggle("Summary Drag Preview", isOn: $summaryDragPreview)
      Picker("Outline Style", selection: $style) {
        ForEach(DemoOutlineStyle.allCases) { Text($0.title).tag($0) }
      }
      Picker("Indentation", selection: $indentationStep) {
        ForEach(IndentationStep.allCases) { Text($0.title).tag($0) }
      }
      #if os(macOS)
        Toggle("Large Rows (AppKit)", isOn: $largeRows)
      #endif
      Divider()
    }
  }
}
