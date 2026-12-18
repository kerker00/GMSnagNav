#if os(iOS)
  import SwiftUI

  /// One row: indentation, disclosure chevron and the host's content.
  struct OutlineRowView<ID: Hashable, Content: View>: View {
    let row: VisibleRow<ID>
    /// The horizontal distance between two nesting levels.
    let indentation: CGFloat
    let isExpanded: Bool
    /// Whether the row reserves its leading disclosure column; drill-down levels have none.
    var showsDisclosure = true
    /// The title of a section header, shown instead of the host's content; `nil` for other rows.
    var sectionTitle: String?
    var badge: OutlineBadge?
    /// Controls of the row in an area of their own; see `outlineRowAccessory(_:)`.
    var accessory: AnyView?
    /// Only a deliberate tap toggles unselectable rows; focus and selection queries never do.
    var togglesOnTap = false
    let toggle: () -> Void
    let content: Content
    @Environment(\.layoutDirection) private var layoutDirection

    var body: some View {
      Group {
        if let sectionTitle {
          // Like the headers of a sidebar list: the title, with the disclosure at the trailing edge.
          HStack(spacing: 4) {
            HStack {
              OutlineBadgedContent(badge: badge) {
                OutlineSectionHeader(title: sectionTitle)
              }
              Spacer(minLength: 0)
            }
            .contentShape(.rect)
            .onTapGesture(perform: toggle)
            disclosure
          }
          // The whole width, not only the title, takes the long press for the context menu.
          .contentShape(.rect)
        } else if let accessory {
          // The accessory stays outside the combined row element, so its controls remain
          // separate accessibility elements.
          HStack(spacing: 8) {
            rowContent
              .frame(maxWidth: .infinity, alignment: .leading)
              .accessibilityElement(children: .combine)
              .modifier(ExpansionAccessibility(row: row, toggle: toggle))
            accessory
              .fixedSize()
          }
          .accessibilityElement(children: .contain)
        } else {
          rowContent
        }
      }
      .modifier(CombinedRowAccessibility(isCombined: sectionTitle != nil || accessory == nil))
      .modifier(
        ExpansionAccessibility(
          row: row, toggle: toggle, isActive: sectionTitle != nil || accessory == nil))
    }

    private var rowContent: some View {
      HStack(spacing: 4) {
        if showsDisclosure { disclosure }
        if togglesOnTap {
          OutlineBadgedContent(badge: badge) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
            .onTapGesture(perform: toggle)
        } else {
          OutlineBadgedContent(badge: badge) { content }
        }
      }
      .padding(.leading, CGFloat(row.depth) * indentation)
    }

    @ViewBuilder private var disclosure: some View {
      if row.isExpandable && row.childCount > 0 {
        Button(action: toggle) {
          Image(systemName: "chevron.forward")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .rotationEffect(.degrees(isExpanded ? (layoutDirection == .rightToLeft ? -90 : 90) : 0))
            .frame(width: 16, height: 16)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHidden(true)
      } else {
        Color.clear.frame(width: 16, height: 16)
      }
    }
  }

  /// Combines the row into one accessibility element, unless it keeps an accessory apart.
  private struct CombinedRowAccessibility: ViewModifier {
    let isCombined: Bool

    func body(content: Content) -> some View {
      if isCombined { content.accessibilityElement(children: .combine) } else { content }
    }
  }

  /// Exposes expanding and collapsing to assistive technologies.
  private struct ExpansionAccessibility<ID: Hashable>: ViewModifier {
    let row: VisibleRow<ID>
    let toggle: () -> Void
    var isActive = true

    func body(content: Content) -> some View {
      if isActive && row.isExpandable && row.childCount > 0 {
        content
          .accessibilityValue(
            row.isExpanded ? Text("Expanded", bundle: .module) : Text("Collapsed", bundle: .module)
          )
          .accessibilityAction(
            named: row.isExpanded
              ? Text("Collapse", bundle: .module) : Text("Expand", bundle: .module),
            toggle)
      } else {
        content
      }
    }
  }
#endif
