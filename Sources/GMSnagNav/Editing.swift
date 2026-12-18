import SwiftUI

extension SnagOutline {
  /// Lets the user select several rows on iOS and iPadOS, for actions such as Delete and Move,
  /// like the Select mode of the Files app.
  ///
  /// While `isEditing` is true, each row shows a selection circle, and a tap adds the row to
  /// `selection` or removes it, without changing the outline's normal selection or opening a
  /// detail. Containers are selected too: in a drill-down level, a tap selects a folder instead
  /// of opening it. Swipe actions, pull to refresh and renaming pause; context menus act on the
  /// rows selected for editing.
  ///
  /// ```swift
  /// @State private var isEditing = false
  /// @State private var picked: Set<Item.ID> = []
  ///
  /// SnagOutline(library.roots, children: \.children, selection: $selection) { item in
  ///   OutlineLabel(item.name, systemImage: item.systemImage)
  /// }
  /// .outlineEditing(isEditing, selection: $picked)
  /// .toolbar {
  ///   Button(isEditing ? "Done" : "Select") {
  ///     isEditing.toggle()
  ///     picked = []
  ///   }
  ///   if isEditing {
  ///     ToolbarItemGroup(placement: .bottomBar) {
  ///       Button("Delete", systemImage: "trash", role: .destructive) { delete(picked) }
  ///         .disabled(picked.isEmpty)
  ///     }
  ///   }
  /// }
  /// ```
  ///
  /// Your app owns both the editing state and the selection, and performs the actions. To use
  /// SwiftUI's `EditButton`, pass `editMode.isEditing` from an `EditMode` binding that you place
  /// in the environment.
  ///
  /// The selection holds only rows the user can see. Collapsing a container removes the rows
  /// below it; with ``outlineDrillDown(path:level:)``, the selection belongs to the level on top
  /// and is emptied when another level opens or closes. Elements that disappear from the data
  /// leave the selection. Clear the selection yourself when editing ends.
  ///
  /// macOS has no editing mode: selecting several rows works there with Command and Shift and
  /// the outline's normal selection. The outline ignores this modifier on macOS.
  ///
  /// - Parameters:
  ///   - isEditing: Whether the outline is in its editing mode.
  ///   - selection: The rows selected for editing.
  ///   - canSelect: Whether the user can select an element while editing; every element by
  ///     default. Section headers are never selected. Independent of
  ///     ``outlineSelectable(_:)``, which governs the normal selection.
  public func outlineEditing(
    _ isEditing: Bool,
    selection: Binding<Set<ID>>,
    canSelect: ((Element) -> Bool)? = nil
  ) -> Self {
    var copy = self
    copy.behavior.editing = OutlineEditing(
      isEditing: isEditing, selection: selection, canSelect: canSelect)
    return copy
  }
}

/// The editing mode set by `outlineEditing(_:selection:canSelect:)`.
struct OutlineEditing<Element: Identifiable> {
  let isEditing: Bool
  let selection: Binding<Set<Element.ID>>
  let canSelect: ((Element) -> Bool)?
}

extension OutlineBehavior {
  /// The editing mode while it is active; `nil` otherwise.
  var activeEditing: OutlineEditing<Element>? {
    guard let editing, editing.isEditing else { return nil }
    return editing
  }
}
