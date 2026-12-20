import SwiftUI

/// How tall an outline row is.
///
/// Rows have the native height of their platform by default. Rows whose content needs more room,
/// such as an ``OutlineLabel`` with a subtitle, opt in to the height of their content.
public enum OutlineRowSizing: Equatable, Sendable {
  /// The platform's native row height, unchanged.
  case native
  /// The measured height of the row's content, and at least `minimumHeight` points for the
  /// whole row. The row grows with its content, such as wrapped text at large text sizes.
  case content(minimumHeight: CGFloat)
}

extension SnagOutline {
  /// Chooses the height of each row.
  ///
  /// ```swift
  /// .outlineRowSizing { item in
  ///   item.location == nil ? .native : .content(minimumHeight: 44)
  /// }
  /// ```
  ///
  /// Rows sized `.native` keep the native height and margins of their platform. Rows sized
  /// `.content` are measured with the width available to their content after indentation,
  /// disclosure, badges and accessories; the minimum height covers the whole row, so margins
  /// already in the row are not added again. Heights are measured again when the content, the
  /// width or the text size changes.
  ///
  /// Apply this modifier directly to the `SnagOutline`, before any other view modifier.
  ///
  /// - Parameter sizing: Returns the sizing of an element's row. Rows are `.native` by default.
  public func outlineRowSizing(_ sizing: @escaping (Element) -> OutlineRowSizing) -> Self {
    var copy = self
    copy.behavior.rowSizing = sizing
    copy.behavior.rowContentKey = nil
    return copy
  }

  /// Chooses the height of each row, and names what the content of content-sized rows depends
  /// on, so the outline measures a row again only when that changes.
  ///
  /// ```swift
  /// .outlineRowSizing(contentKey: { file in [file.name, file.folderName] }) { file in
  ///   file.folderName == nil ? .native : .content(minimumHeight: 44)
  /// }
  /// ```
  ///
  /// Measuring a row lays out its content off screen. Without a key, the outline cannot tell
  /// whether the content changed and measures content-sized rows again on every update of the
  /// view around it, which costs time on the main actor in large outlines. With a key, a row
  /// is measured again only when its key, its width, the text size or the outline's own state
  /// of the row, such as renaming, changes.
  ///
  /// Return everything the row's content, badge and accessory show that can change their
  /// height: for example the title and subtitle, or the element itself when it is `Hashable`
  /// and the row shows nothing else. A key that misses something makes the row keep an outdated
  /// height until something else measures it again.
  ///
  /// On iOS and iPadOS, rows size themselves, and the key is not needed.
  ///
  /// Apply this modifier directly to the `SnagOutline`, before any other view modifier.
  ///
  /// - Parameters:
  ///   - contentKey: Returns what the content of an element's row depends on.
  ///   - sizing: Returns the sizing of an element's row. Rows are `.native` by default.
  public func outlineRowSizing<Key: Hashable>(
    contentKey: @escaping (Element) -> Key,
    _ sizing: @escaping (Element) -> OutlineRowSizing
  ) -> Self {
    var copy = self
    copy.behavior.rowSizing = sizing
    copy.behavior.rowContentKey = { AnyHashable(contentKey($0)) }
    return copy
  }

  /// Adds native controls in an area of their own at the trailing edge of a row, such as an
  /// information button. Section headers show no accessory.
  ///
  /// ```swift
  /// .outlineRowAccessory { item in
  ///   if item.hasDetails {
  ///     Button("Show Info", systemImage: "info.circle") { info = item.id }
  ///       .labelStyle(.iconOnly)
  ///   }
  /// }
  /// ```
  ///
  /// A click or tap on an accessory runs only the accessory's own action: it does not select the
  /// row, run the primary action, expand the row or start a drag. Its controls remain separate
  /// accessibility elements, reachable by VoiceOver and keyboard navigation, next to the row's
  /// combined label. Label the controls; the outline adds no text of its own. Return no content
  /// for rows without an accessory.
  ///
  /// Apply this modifier directly to the `SnagOutline`, before any other view modifier.
  ///
  /// - Parameter accessory: Builds the accessory of an element's row.
  public func outlineRowAccessory<Accessory: View>(
    @ViewBuilder _ accessory: @escaping (Element) -> Accessory
  ) -> Self {
    var copy = self
    copy.behavior.rowAccessory = { AnyView(accessory($0)) }
    return copy
  }
}

/// A row's content with its badge and accessory: the content and badge first, the accessory in
/// its own area at the trailing edge.
struct OutlineRowChrome<Content: View>: View {
  let badge: OutlineBadge?
  let accessory: AnyView?
  @ViewBuilder let content: () -> Content

  var body: some View {
    if let accessory {
      HStack(spacing: 8) {
        OutlineBadgedContent(badge: badge, content: content)
          .frame(maxWidth: .infinity, alignment: .leading)
        #if os(macOS)
          OutlineAccessoryHost(content: accessory)
            .fixedSize()
        #else
          accessory
            .fixedSize()
        #endif
      }
    } else {
      OutlineBadgedContent(badge: badge, content: content)
    }
  }
}

extension OutlineBehavior {
  /// The sizing of an element's row.
  func sizing(of element: Element) -> OutlineRowSizing {
    rowSizing?(element) ?? .native
  }

  /// Asks for an element's sizing, content key and accessory once, when a row needs them, and
  /// remembers them in `values`.
  ///
  /// Visible rows read them again in their bodies, where SwiftUI tracks the host state they
  /// depend on; see `OutlineRowValuesReader`.
  func resolvingRowSizingAndAccessories(values: OutlineRowValues<Element.ID> = .init()) -> Self {
    var copy = self
    if let sizing = liveRowSizing ?? rowSizing {
      copy.liveRowSizing = sizing
      copy.rowSizing = { element in values.value(\.sizes, of: element.id) { sizing(element) } }
    }
    if let contentKey = liveRowContentKey ?? rowContentKey {
      copy.liveRowContentKey = contentKey
      copy.rowContentKey = { element in
        values.value(\.contentKeys, of: element.id) { contentKey(element) }
      }
    }
    if let accessory = liveRowAccessory ?? rowAccessory {
      copy.liveRowAccessory = accessory
      copy.rowAccessory = { element in
        values.value(\.accessories, of: element.id) { accessory(element) }
      }
    }
    return copy
  }
}
