import SwiftUI

/// A row title with an icon that shows its whole text in a tooltip when the row is too narrow.
///
/// Use it like `Label` for the rows of a ``SnagOutline``:
///
/// ```swift
/// SnagOutline(items, children: \.children, selection: $selection) { item in
///   OutlineLabel(item.name, systemImage: item.systemImage)
/// }
/// ```
///
/// A title that does not fit ends in an ellipsis, and resting the pointer on it shows the whole
/// title in a tooltip, like the rows of native sidebars on macOS. A title that fits shows no
/// tooltip. On iPhone, which has no pointer, it behaves like a plain `Label`.
///
/// While its row is being renamed — see `outlineRenaming(_:canRename:onRename:)` — the title
/// turns into a text field.
///
/// The icon sits in a column of fixed width, as in native sidebars, so the titles of rows with
/// different symbols start at the same position on each level. The column scales with Dynamic
/// Type; a symbol wider than the column widens it.
///
/// An optional subtitle, such as a location, sits below the title in the same text column, in a
/// smaller secondary style. Title and subtitle form one accessibility element; the subtitle is
/// part of the label, not a row of its own. Rows with a subtitle are taller than native rows:
/// give them room with ``SnagOutline/outlineRowSizing(_:)``. In the results of a compact search,
/// a label without a subtitle shows the containers above the match instead; see
/// ``SnagOutline/outlineSearch(text:isPresented:prompt:matches:title:)``.
public struct OutlineLabel: View {
  private let title: String
  private let subtitle: String?
  private let systemImage: String
  private let allowsWrapping: Bool

  /// Creates a label with a title, an optional subtitle and the name of an SF Symbol.
  ///
  /// - Parameters:
  ///   - title: The row's title.
  ///   - subtitle: Secondary text below the title, or `nil` for a single-line label.
  ///   - systemImage: The name of an SF Symbol.
  ///   - allowsWrapping: Whether title and subtitle wrap onto further lines instead of ending in
  ///     an ellipsis. Accessibility text sizes always wrap.
  public init(
    _ title: String, subtitle: String? = nil, systemImage: String, allowsWrapping: Bool = false
  ) {
    self.title = title
    self.subtitle = subtitle.flatMap { $0.isEmpty ? nil : $0 }
    self.systemImage = systemImage
    self.allowsWrapping = allowsWrapping
  }

  @Environment(\.outlineRenameSession) private var renameSession
  @Environment(\.outlineSearchOrigin) private var searchOrigin
  @ScaledMetric(relativeTo: .body) private var iconColumnWidth = Self.iconColumnWidth
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @Environment(\.backgroundProminence) private var backgroundProminence
  @Environment(\.outlineRowTextSize) private var rowTextSize

  /// The content of the label.
  public var body: some View {
    #if os(iOS)
      // There is one title on iOS. Keep its native text metadata for Dynamic Type auditing;
      // the decorative icon is hidden and the containing row combines the accessible title.
      label
    #else
      if renameSession != nil {
        label
      } else {
        label
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(accessibilityText)
          // Without a trait, the combined element has no role on macOS 27.
          .accessibilityAddTraits(.isStaticText)
      }
    #endif
  }

  /// The title, followed by the subtitle when there is one.
  var accessibilityText: String {
    shownSubtitle.map { "\(title), \($0)" } ?? title
  }

  /// The subtitle, or in a compact search's results the containers above the match.
  private var shownSubtitle: String? { subtitle ?? searchOrigin }

  private var wraps: Bool { allowsWrapping || dynamicTypeSize.isAccessibilitySize }

  @ViewBuilder private var label: some View {
    #if os(iOS)
      if shownSubtitle != nil || wraps {
        titleAlignedLabel
      } else {
        plainLabel
      }
    #else
      plainLabel
    #endif
  }

  private var plainLabel: some View {
    Label {
      text
    } icon: {
      OutlineLabelIcon(systemImage: systemImage, width: iconColumnWidth)
    }
  }

  @ViewBuilder private var text: some View {
    if let subtitle = shownSubtitle {
      VStack(alignment: .leading, spacing: Self.subtitleSpacing) {
        titleText
          .anchorPreference(key: OutlineLabelAnchors.self, value: .bounds) {
            OutlineLabelAnchors(title: $0)
          }
        subtitleText(subtitle)
      }
    } else {
      titleText
        .anchorPreference(key: OutlineLabelAnchors.self, value: .bounds) {
          OutlineLabelAnchors(title: $0)
        }
    }
  }

  #if os(iOS)
    /// A label whose icon lines up with the first line of the title rather than with the middle
    /// of all its lines, as in native lists. The label keeps its native layout with a hidden
    /// icon, so the text column stays where it is in other rows, and the visible icon is laid
    /// over the hidden one, at the height of the title's first line. This also holds when a
    /// host's label style adds lines below the title.
    private var titleAlignedLabel: some View {
      Label {
        text
      } icon: {
        OutlineLabelIcon(systemImage: systemImage, width: iconColumnWidth)
          .hidden()
          .anchorPreference(key: OutlineLabelAnchors.self, value: .bounds) {
            OutlineLabelAnchors(icon: $0)
          }
      }
      .overlayPreferenceValue(OutlineLabelAnchors.self) { anchors in
        GeometryReader { proxy in
          if let icon = anchors.icon, let title = anchors.title {
            let iconFrame = proxy[icon]
            let titleFrame = proxy[title]
            let lineHeight = Self.titleLineHeight(dynamicTypeSize)
            OutlineLabelIcon(systemImage: systemImage, width: iconColumnWidth)
              // List rows draw a label's icon one scale larger than plain text, in the accent
              // color, and white on a selected row.
              .imageScale(.large)
              .foregroundStyle(
                backgroundProminence == .increased ? AnyShapeStyle(.primary) : AnyShapeStyle(.tint)
              )
              .frame(width: iconFrame.width)
              .position(
                x: iconFrame.midX,
                y: titleFrame.minY + min(titleFrame.height, lineHeight) / 2)
          }
        }
      }
    }
  #endif

  @ViewBuilder private var titleText: some View {
    if renameSession != nil {
      OutlineRenamableText(title)
    } else if allowsWrapping {
      Text(title)
        .fixedSize(horizontal: false, vertical: true)
    } else {
      fittingTitle
    }
  }

  private func subtitleText(_ subtitle: String) -> some View {
    Text(subtitle)
      #if os(macOS)
        .font(rowTextSize.map { .system(size: max($0 - 2, 10)) } ?? .footnote)
      #else
        .font(.footnote)
      #endif
      .foregroundStyle(.secondary)
      .lineLimit(wraps ? nil : 1)
      .truncationMode(.tail)
      .fixedSize(horizontal: false, vertical: true)
      #if os(macOS)
        // Like the title: a tooltip with the whole text while it is cut short.
        .modifier(OptionalHelp(text: wraps ? nil : subtitle))
      #endif
  }

  @ViewBuilder private var fittingTitle: some View {
    #if os(iOS)
      // UIKit supplies the row's width. A single Text avoids exposing the hidden, fixed-width
      // alternative of ViewThatFits to accessibility clipping checks.
      Text(title)
        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
        .fixedSize(horizontal: false, vertical: true)
    #else
      // Pure SwiftUI on purpose: an AppKit text field in a row breaks the row's context menu.
      if dynamicTypeSize.isAccessibilitySize {
        Text(title)
          .fixedSize(horizontal: false, vertical: true)
      } else {
        ViewThatFits(in: .horizontal) {
          Text(title)
            .fixedSize()
          Text(title)
            .lineLimit(1)
            .truncationMode(.tail)
            .help(title)
        }
      }
    #endif
  }
}

extension OutlineLabel {
  /// The width of the icon column at the default text size, as in native sidebar rows.
  #if os(macOS)
    static let iconColumnWidth: CGFloat = 20
  #else
    static let iconColumnWidth: CGFloat = 28
  #endif

  /// The space between title and subtitle.
  static let subtitleSpacing: CGFloat = 2

  #if os(iOS)
    /// The height of one line of body text at `size`, the title's font in list rows.
    static func titleLineHeight(_ size: DynamicTypeSize) -> CGFloat {
      UIFont.preferredFont(
        forTextStyle: .body,
        compatibleWith: UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size))
      ).lineHeight
    }
  #endif

}

/// Where an ``OutlineLabel`` puts its title and its icon, to line the icon up with the title.
struct OutlineLabelAnchors: PreferenceKey {
  var title: Anchor<CGRect>?
  var icon: Anchor<CGRect>?

  static let defaultValue = OutlineLabelAnchors()

  static func reduce(value: inout OutlineLabelAnchors, nextValue: () -> OutlineLabelAnchors) {
    let next = nextValue()
    value.title = value.title ?? next.title
    value.icon = value.icon ?? next.icon
  }
}

/// The icon of an ``OutlineLabel``: the symbol centred in a column of at least `width`.
struct OutlineLabelIcon: View {
  let systemImage: String
  let width: CGFloat

  var body: some View {
    Image(systemName: systemImage)
      .frame(minWidth: width)
      .accessibilityHidden(true)
  }
}

#if os(macOS)
  /// A tooltip only when there is a text for it.
  struct OptionalHelp: ViewModifier {
    let text: String?

    func body(content: Content) -> some View {
      if let text { content.help(text) } else { content }
    }
  }
#endif
