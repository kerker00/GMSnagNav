#if os(macOS)
  import AppKit
  import SwiftUI

  /// Hosts a row's accessory in a view of its own. `NSOutlineView` takes clicks on its rows for
  /// selection, double-click and drag; it lets this view handle its clicks instead (see
  /// `SnagOutlineView.validateProposedFirstResponder(_:for:)`), so an accessory's controls work
  /// without selecting or opening the row.
  struct OutlineAccessoryHost: NSViewRepresentable {
    let content: AnyView

    func makeNSView(context: Context) -> OutlineAccessoryHostingView {
      let view = OutlineAccessoryHostingView(rootView: rooted(in: context.environment))
      view.sizingOptions = [.intrinsicContentSize]
      return view
    }

    func updateNSView(_ view: OutlineAccessoryHostingView, context: Context) {
      view.rootView = rooted(in: context.environment)
    }

    func sizeThatFits(
      _ proposal: ProposedViewSize, nsView: OutlineAccessoryHostingView, context: Context
    ) -> CGSize? {
      nsView.fittingSize
    }

    /// The accessory with the row's environment: its font, locale and selection prominence.
    private func rooted(in environment: EnvironmentValues) -> AnyView {
      AnyView(content.environment(\.self, environment))
    }
  }

  /// The view of a row's accessory; clicks inside it belong to the accessory, not to the row.
  final class OutlineAccessoryHostingView: NSHostingView<AnyView> {}

  extension NSView {
    /// Whether the view is, or lies inside, a row's accessory.
    var isInOutlineAccessory: Bool {
      var view: NSView? = self
      while let current = view {
        if current is OutlineAccessoryHostingView { return true }
        if current is NSTableView { return false }
        view = current.superview
      }
      return false
    }
  }
#endif
