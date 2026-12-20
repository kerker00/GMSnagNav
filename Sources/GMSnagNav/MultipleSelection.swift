import SwiftUI

extension SnagOutline {
  /// Lets the user select several rows on macOS while the single selection keeps naming the
  /// element whose detail is shown.
  ///
  /// Use this on an outline with single selection, such as a document sidebar. A click or the
  /// arrow keys select one row and set `selection`, as before, so its detail opens.
  /// Command-click and Shift-click select several rows: `selection` then stays as it was, the
  /// detail keeps showing, and `rows` names every selected row. Context menus, the primary
  /// action and ``outlineDeleteAction(_:)`` receive the selected rows.
  ///
  /// ```swift
  /// SnagOutline(library.roots, children: \.children, selection: $shownDocument) { item in
  ///   OutlineLabel(item.name, systemImage: item.systemImage)
  /// }
  /// .outlineMultipleSelection($selectedRows)
  /// ```
  ///
  /// With one row selected, `rows` holds just that row; without a selection it is empty. When
  /// your app changes `selection` to an element outside `rows`, for example because it opened
  /// another document, the outline selects only that element again.
  ///
  /// On iOS the outline keeps single selection, so a tap still opens a row, and `rows` follows
  /// `selection`. Several rows are picked there with
  /// ``outlineEditing(_:selection:canSelect:)``.
  ///
  /// Outlines created with a set of identifiers or without selection ignore this modifier.
  /// Apply it directly to the `SnagOutline`, before any other view modifier.
  ///
  /// - Parameter rows: The identifiers of all selected rows.
  public func outlineMultipleSelection(_ rows: Binding<Set<ID>>) -> Self {
    var copy = self
    copy.behavior.selectedRows = rows
    return copy
  }

  /// The selection the renderers use: several rows on macOS with
  /// `outlineMultipleSelection(_:)`, otherwise the host's own.
  var effectiveSelection: OutlineSelection<ID> {
    guard case .single(let shown) = selection, let rows = behavior.selectedRows else {
      return selection
    }
    #if os(macOS)
      return .multiple(
        Binding(
          get: {
            OutlineSelectedRows.displayed(shown: shown.wrappedValue, rows: rows.wrappedValue)
          },
          set: { selected in
            let change = OutlineSelectedRows.userSelected(selected, shown: shown.wrappedValue)
            if rows.wrappedValue != change.rows { rows.wrappedValue = change.rows }
            if shown.wrappedValue != change.shown { shown.wrappedValue = change.shown }
          }))
    #else
      return selection
    #endif
  }
}

/// Keeps the rows of `outlineMultipleSelection(_:)` in step with the shown element.
struct OutlineSelectedRowsSync<ID: Hashable>: ViewModifier {
  let selection: OutlineSelection<ID>
  let rows: Binding<Set<ID>>?

  func body(content: Content) -> some View {
    if case .single(let shown) = selection, let rows {
      content.onChange(of: shown.wrappedValue, initial: true) { _, element in
        let kept = OutlineSelectedRows.afterHostChange(shown: element, rows: rows.wrappedValue)
        if kept != rows.wrappedValue { rows.wrappedValue = kept }
      }
    } else {
      content
    }
  }
}

/// The rules of `outlineMultipleSelection(_:)`, independent of a view.
enum OutlineSelectedRows {
  /// The rows the outline shows as selected.
  static func displayed<ID: Hashable>(shown: ID?, rows: Set<ID>) -> Set<ID> {
    rows.count > 1 ? rows : shown.map { [$0] } ?? []
  }

  /// A selection the user made: one row or none becomes the shown element; several rows leave
  /// the shown element as it is.
  static func userSelected<ID: Hashable>(_ selected: Set<ID>, shown: ID?) -> (
    rows: Set<ID>, shown: ID?
  ) {
    selected.count > 1 ? (selected, shown) : (selected, selected.first)
  }

  /// The rows after the host changed the shown element: kept while they contain it, otherwise
  /// only the new element.
  static func afterHostChange<ID: Hashable>(shown: ID?, rows: Set<ID>) -> Set<ID> {
    if let shown {
      return rows.count > 1 && rows.contains(shown) ? rows : [shown]
    }
    return rows.count > 1 ? rows : []
  }
}
