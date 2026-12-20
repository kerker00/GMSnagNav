#if os(macOS)
  import AppKit

  /// The outline view used by GMSnagNav, with hooks the delegate API does not offer.
  final class SnagOutlineView: NSOutlineView {
    /// Called for Return and Enter; returns whether the key press was handled.
    var onReturn: (() -> Bool)?
    /// Opens the selection without starting renaming, as in the Finder.
    var onPrimaryAction: (() -> Bool)?
    var onReorder: ((OutlineReorderDirection) -> Bool)?
    var onHierarchyMove: ((OutlineHierarchyDirection) -> Bool)?
    var outlineLayoutDirection: NSUserInterfaceLayoutDirection?
    /// Called for the forward and backward arrows without modifiers; returns whether the key
    /// press was handled. Forward is Right, or Left in a right-to-left interface.
    var onHorizontalArrow: ((_ forward: Bool) -> Bool)?
    /// Set while rows show SwiftUI context menus of their own. A right-click on a row outside
    /// its content, such as in its indentation, then shows no menu rather than letting the event
    /// reach the menu for empty space around the outline.
    var rowsShowHostedMenus = false
    /// Called when a drag leaves the outline; the data source has no such callback.
    var onDragExit: (() -> Void)?
    /// Called for Delete, Forward Delete and Command-Delete; returns whether the key press was
    /// handled.
    var onDelete: (() -> Bool)?

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
      super.draggingExited(sender)
      onDragExit?()
    }

    /// Lets the controls of a row's accessory take their clicks, instead of the outline selecting,
    /// opening or dragging the row.
    override func validateProposedFirstResponder(_ responder: NSResponder, for event: NSEvent?)
      -> Bool
    {
      if (responder as? NSView)?.isInOutlineAccessory == true { return true }
      return super.validateProposedFirstResponder(responder, for: event)
    }

    override func rightMouseDown(with event: NSEvent) {
      if rowsShowHostedMenus, row(at: convert(event.locationInWindow, from: nil)) >= 0 { return }
      super.rightMouseDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
      if ownsKeyboardFocus, let direction = hierarchyDirection(event),
        onHierarchyMove?(direction) == true
      {
        return true
      }
      if ownsKeyboardFocus, let direction = reorderingDirection(event),
        onReorder?(direction) == true
      {
        return true
      }
      // AppKit routes Command shortcuts through key equivalents before keyDown. Other controls,
      // including the inline rename field, keep their shortcuts while they own the focus.
      if ownsKeyboardFocus, isPrimaryAction(event), onPrimaryAction?() == true {
        return true
      }
      // Before the menu bar sees it, so a menu's Command-Delete still reaches other views.
      if ownsKeyboardFocus, isDelete(event, modifiers: .command), onDelete?() == true {
        return true
      }
      return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
      // A hosted text field can forward an unhandled event along the responder chain.
      // Do not interpret that event as an outline command while the field owns the focus.
      guard window == nil || ownsKeyboardFocus else {
        super.keyDown(with: event)
        return
      }
      let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        .subtracting([.numericPad, .function, .capsLock])
      if let direction = hierarchyDirection(event), onHierarchyMove?(direction) == true { return }
      if let direction = reorderingDirection(event), onReorder?(direction) == true { return }
      if isPrimaryAction(event), onPrimaryAction?() == true {
        return
      }
      let isReturn = event.keyCode == 36 || event.keyCode == 76
      if isReturn, modifiers.isEmpty, onReturn?() == true { return }
      if isDelete(event, modifiers: []) || isDelete(event, modifiers: .command),
        onDelete?() == true
      {
        return
      }
      if modifiers.isEmpty, event.keyCode == 123 || event.keyCode == 124 {
        let isRight = event.keyCode == 124
        let forward =
          (outlineLayoutDirection ?? userInterfaceLayoutDirection) == .rightToLeft
          ? !isRight : isRight
        if onHorizontalArrow?(forward) == true { return }
      }
      super.keyDown(with: event)
    }

    /// Transfers focus for a row click without taking it from an embedded editor or control.
    func takeKeyboardFocusForRowClick(at location: NSPoint?) {
      if let location {
        var hit = hitTest(convert(location, to: superview))
        while let view = hit, view !== self {
          if view is NSText || view is NSControl { return }
          hit = view.superview
        }
      }
      window?.makeFirstResponder(self)
    }

    var ownsKeyboardFocus: Bool {
      guard let responder = window?.firstResponder else { return false }
      if responder === self { return true }
      // SwiftUI row content may own the focus instead of the enclosing outline. It still
      // represents the row, but text editors and interactive controls keep their shortcuts.
      guard let view = responder as? NSView, view.isDescendant(of: self),
        !(view is NSText), !(view is NSControl)
      else { return false }
      return true
    }

    private func isPrimaryAction(_ event: NSEvent) -> Bool {
      let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        .subtracting([.numericPad, .function, .capsLock])
      return modifiers == .command
        && (event.keyCode == 125 || event.charactersIgnoringModifiers?.lowercased() == "o")
    }

    /// Delete (Backspace) or Forward Delete with exactly the given modifiers.
    private func isDelete(_ event: NSEvent, modifiers expected: NSEvent.ModifierFlags) -> Bool {
      let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        .subtracting([.numericPad, .function, .capsLock])
      return modifiers == expected && (event.keyCode == 51 || event.keyCode == 117)
    }

    private func reorderingDirection(_ event: NSEvent) -> OutlineReorderDirection? {
      let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        .subtracting([.numericPad, .function, .capsLock])
      guard modifiers == [.command, .option] else { return nil }
      switch event.keyCode {
      case 126: return .up
      case 125: return .down
      default: return nil
      }
    }

    private func hierarchyDirection(_ event: NSEvent) -> OutlineHierarchyDirection? {
      let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        .subtracting([.numericPad, .function, .capsLock])
      guard modifiers == [.command, .option], event.keyCode == 123 || event.keyCode == 124
      else { return nil }
      let forward =
        (event.keyCode == 124)
        != ((outlineLayoutDirection ?? userInterfaceLayoutDirection) == .rightToLeft)
      return forward ? .indent : .outdent
    }
  }

  /// Receives the outline's click actions and forwards them to closures.
  ///
  /// Target-action needs Objective-C selectors, which generic types cannot provide, so the
  /// generic coordinator routes its clicks through this small object.
  @MainActor
  final class OutlineClickTarget: NSObject {
    var onClick: (() -> Void)?
    var onDoubleClick: (() -> Void)?

    @objc func click(_ sender: Any?) {
      onClick?()
    }

    @objc func doubleClick(_ sender: Any?) {
      onDoubleClick?()
    }
  }
#endif
