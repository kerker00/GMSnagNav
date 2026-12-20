#if os(iOS)
  import SwiftUI

  /// "Select" and "Done" for an outline's editing mode, and the actions for the picked rows in
  /// the bottom bar, like the Files app.
  ///
  /// Put it into the toolbar of the view that shows the outline, or of a level of
  /// ``SnagOutline/outlineDrillDown(path:level:)``, together with
  /// ``SnagOutline/outlineEditing(_:selection:canSelect:)`` on the outline:
  ///
  /// ```swift
  /// .toolbar {
  ///   OutlineEditingToolbar(isEditing: $isEditing, selection: $picked) { ids in
  ///     [
  ///       .menu("Move To", systemImage: "folder", children: moveActions(ids)),
  ///       .divider,
  ///       .action("Delete", systemImage: "trash", role: .destructive) { delete(ids) },
  ///     ]
  ///   }
  /// }
  /// ```
  ///
  /// "Select" starts editing; "Done" ends it and empties the selection. While editing, each item
  /// becomes a button or menu in the bottom bar; a divider leaves flexible space between
  /// them. The items are disabled while no row is picked. Choosing an action ends editing,
  /// including an action in a submenu, such as one from
  /// ``OutlineActions/destinationItems(for:operation:expanded:isAvailable:rootTitle:locale:onCompletion:title:)``.
  public struct OutlineEditingToolbar<ID: Hashable>: ToolbarContent {
    @Binding private var isEditing: Bool
    @Binding private var selection: Set<ID>
    private let actions: (Set<ID>) -> [OutlineMenuItem]
    private let locale: Locale

    /// Creates the editing controls.
    ///
    /// - Parameters:
    ///   - isEditing: Whether the outline is in its editing mode.
    ///   - selection: The rows picked while editing, as passed to `outlineEditing`.
    ///   - locale: Formats the built-in "Select" and "Done".
    ///   - actions: Builds the bottom bar's items for the picked rows.
    public init(
      isEditing: Binding<Bool>, selection: Binding<Set<ID>>, locale: Locale = .current,
      actions: @escaping (Set<ID>) -> [OutlineMenuItem]
    ) {
      _isEditing = isEditing
      _selection = selection
      self.locale = locale
      self.actions = actions
    }

    /// The toolbar items.
    public var body: some ToolbarContent {
      ToolbarItem(placement: .topBarTrailing) {
        if isEditing {
          Button(outlineLocalized("Done", locale: locale)) { endEditing() }
            .fontWeight(.semibold)
        } else {
          Button(outlineLocalized("Select", locale: locale)) { isEditing = true }
        }
      }
      if isEditing {
        ToolbarItemGroup(placement: .bottomBar) {
          let picked = selection
          let items = actions(picked).map { $0.endingEditing(endEditing) }
          ForEach(items.indices, id: \.self) { index in
            let item = items[index]
            switch item.kind {
            case .divider:
              Spacer()
            default:
              OutlineMenuItemsView(items: [item])
                .disabled(picked.isEmpty)
            }
          }
        }
      }
    }

    private func endEditing() {
      isEditing = false
      selection = []
    }
  }

  extension OutlineMenuItem {
    /// The same item whose actions, also in submenus, end editing after they ran.
    @MainActor func endingEditing(_ end: @escaping @MainActor () -> Void) -> Self {
      switch kind {
      case .action(let perform):
        return Self(
          kind: .action {
            perform()
            end()
          }, title: title, systemImage: systemImage, isDestructive: isDestructive,
          isDisabled: isDisabled)
      case .menu(let children):
        return Self(
          kind: .menu(children.map { $0.endingEditing(end) }), title: title,
          systemImage: systemImage, isDestructive: isDestructive, isDisabled: isDisabled)
      case .divider:
        return self
      }
    }
  }
#endif
