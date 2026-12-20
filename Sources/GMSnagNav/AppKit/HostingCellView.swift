#if os(macOS)
  import AppKit
  import SwiftUI

  /// A table cell that shows the host's SwiftUI row content.
  ///
  /// AppKit tells cells about the selection through `backgroundStyle`: `.emphasized` while the
  /// row is selected in a focused outline. The cell forwards that as SwiftUI's
  /// `backgroundProminence`, so hierarchical styles such as `.primary` and `.secondary` switch to
  /// their high-contrast variants on the accent-colored selection — just like rows of a native
  /// SwiftUI `List`.
  ///
  /// AppKit also tells cells the row size — small, medium or large, following the sidebar icon
  /// size in System Settings for source lists. Native cells then use 11, 13 or 15 point text and
  /// symbols; the cell passes the same size to the SwiftUI content as its default font.
  final class HostingCellView: NSTableCellView {
    static let reuseIdentifier = NSUserInterfaceItemIdentifier("GMSnagNav.HostingCell")

    let hostingView = RowHostingView(rootView: AnyView(EmptyView()))
    private var content = AnyView(EmptyView())
    private lazy var trailingConstraint = hostingView.trailingAnchor.constraint(
      equalTo: trailingAnchor)

    /// The space kept free at the trailing edge, such as in plain outlines whose cells reach the
    /// edge of the row.
    var trailingInset: CGFloat = 0 {
      didSet { if trailingInset != oldValue { needsLayout = true } }
    }

    /// Whether the cell heads a section in a source list. AppKit shows a show/hide button at its
    /// trailing edge while the pointer rests on it and shrinks the cell to make room; the content
    /// keeps that room at all times, so accessories such as badges stay in place.
    var reservesShowHideButton = false {
      didSet { if reservesShowHideButton != oldValue { needsLayout = true } }
    }

    /// The room for the show/hide button, measured from the trailing edge of the row.
    static var showHideButtonReserve: CGFloat { 26 }

    init() {
      super.init(frame: .zero)
      identifier = Self.reuseIdentifier

      hostingView.translatesAutoresizingMaskIntoConstraints = false
      // Let the outline decide the row height; the hosted content is centered in it.
      hostingView.sizingOptions = []
      addSubview(hostingView)
      NSLayoutConstraint.activate([
        hostingView.leadingAnchor.constraint(equalTo: leadingAnchor),
        trailingConstraint,
        hostingView.topAnchor.constraint(equalTo: topAnchor),
        hostingView.bottomAnchor.constraint(equalTo: bottomAnchor),
      ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
      nil
    }

    /// Called after layout with the width left for the content when it changed; content-sized
    /// rows are measured again for it.
    var onContentWidthChange: ((CGFloat) -> Void)?

    /// Supplies the row's custom actions when assistive technology asks for them.
    ///
    /// Working them out validates moves against the host, which cost about a twentieth of the
    /// time spent scrolling a large outline when every new row did it up front.
    var customActions: (() -> [NSAccessibilityCustomAction])?

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
      customActions?() ?? super.accessibilityCustomActions()
    }
    private var reportedContentWidth: CGFloat?

    override func layout() {
      var inset = trailingInset
      if reservesShowHideButton, let row = superview {
        let limit =
          convert(NSPoint(x: row.bounds.maxX, y: 0), from: row).x
          - Self.showHideButtonReserve
        inset = max(inset, bounds.maxX - limit)
      }
      if trailingConstraint.constant != -inset { trailingConstraint.constant = -inset }
      super.layout()
      let width = max(0, bounds.width - inset)
      if let onContentWidthChange, width > 0, width != reportedContentWidth {
        reportedContentWidth = width
        onContentWidthChange(width)
      }
    }

    /// Forgets the reported width, so a reused cell reports its width for its new element.
    func resetContentWidth() {
      reportedContentWidth = nil
      onContentWidthChange = nil
    }

    override var backgroundStyle: NSView.BackgroundStyle {
      didSet {
        if backgroundStyle != oldValue { render() }
      }
    }

    override var rowSizeStyle: NSTableView.RowSizeStyle {
      didSet {
        if rowSizeStyle != oldValue { render() }
      }
    }

    /// The point size of native text in rows of the current size, or `nil` for custom sizes.
    var fontSize: CGFloat? { Self.fontSize(for: rowSizeStyle) }

    /// Preserves state for the same element and resets it when AppKit reuses the cell.
    func show(_ content: AnyView, for id: AnyHashable) {
      self.content = AnyView(content.id(id))
      render()
    }

    private func render() {
      hostingView.rootView = AnyView(
        Self.decorated(content, fontSize: fontSize, emphasized: backgroundStyle == .emphasized))
    }

    /// The content as the cell shows it: in the row size's font and selection prominence.
    static func decorated(_ content: AnyView, fontSize: CGFloat?, emphasized: Bool) -> some View {
      content
        .font(fontSize.map { .system(size: $0) })
        .environment(\.outlineRowTextSize, fontSize)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .environment(\.backgroundProminence, emphasized ? .increased : .standard)
    }

    /// The point size of native text in rows of a size style, or `nil` for custom sizes.
    static func fontSize(for style: NSTableView.RowSizeStyle) -> CGFloat? {
      switch style {
      case .small: 11
      case .medium: 13
      case .large: 15
      default: nil
      }
    }
  }

  /// Hosts a row's SwiftUI content as part of its cell. As an accessibility element of its own,
  /// the hosting view adds an unnamed group between the cell and the content.
  final class RowHostingView: NSHostingView<AnyView> {
    override func isAccessibilityElement() -> Bool { false }
  }
#endif
