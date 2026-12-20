import SwiftUI

extension SnagOutline {
  /// Performs an action when the user presses Delete with rows selected.
  ///
  /// The action runs for Delete (Backspace), Forward Delete and Command-Delete on macOS, and for
  /// the same keys on a hardware keyboard on iPad and iPhone, while the outline has the keyboard
  /// focus. It receives the selected rows that are still in the data: all rows of a multiple
  /// selection or of ``outlineMultipleSelection(_:)``, the rows picked in
  /// ``outlineEditing(_:selection:canSelect:)`` while editing, otherwise the selected row. Without
  /// selected rows, the key does nothing.
  ///
  /// GMSnagNav deletes nothing itself. Ask before deleting when your app cannot undo it, and
  /// offer the same action in a context menu or a menu command, which show it to the user:
  ///
  /// ```swift
  /// .outlineDeleteAction { ids in library.askToDelete(ids) }
  /// ```
  ///
  /// A text field in a row, such as the rename field, keeps these keys for its text. Because the
  /// outline only handles them while it has the focus, a menu command with Command-Delete keeps
  /// working in other views of the window, such as a text editor.
  ///
  /// Apply this modifier directly to the `SnagOutline`, before any other view modifier.
  ///
  /// - Parameter action: Receives the identifiers of the selected rows.
  public func outlineDeleteAction(_ action: @escaping (Set<ID>) -> Void) -> Self {
    var copy = self
    copy.behavior.deleteAction = action
    return copy
  }
}
