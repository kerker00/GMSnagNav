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

  /// Evaluate the providers in the SwiftUI body, where reads of observable host state are tracked.
  func resolvingRowSizingAndAccessories(in tree: OutlineTree<Element>) -> Self {
    guard rowSizing != nil || rowAccessory != nil else { return self }
    var sizes: [Element.ID: OutlineRowSizing] = [:]
    var keys: [Element.ID: AnyHashable] = [:]
    var accessories: [Element.ID: AnyView] = [:]
    var pending = tree.roots
    while let id = pending.popLast() {
      if let element = tree.element(id) {
        if let rowSizing, case let value = rowSizing(element), value != .native {
          sizes[id] = value
          // Only content-sized rows are measured.
          if let rowContentKey { keys[id] = rowContentKey(element) }
        }
        if let rowAccessory { accessories[id] = rowAccessory(element) }
      }
      pending.append(contentsOf: tree.children(of: id))
    }
    var copy = self
    if rowSizing != nil { copy.rowSizing = { sizes[$0.id] ?? .native } }
    if rowContentKey != nil { copy.rowContentKey = { keys[$0.id] } }
    if rowAccessory != nil { copy.rowAccessory = { accessories[$0.id] } }
    return copy
  }
}
