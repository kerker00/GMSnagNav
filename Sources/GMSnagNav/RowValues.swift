import SwiftUI

/// The host's answers for single elements — badge, pin, row sizing, accessory and hierarchy
/// eligibility — asked for when a row needs them and kept until the next update.
///
/// Asking for every element in the SwiftUI body cost about 3 µs per element on each update, also
/// for rows that were collapsed or scrolled away. Now the body only creates an empty store; each
/// visible row reads its own values in its body through `OutlineRowValuesReader`, where SwiftUI
/// tracks the host state they depend on, and tells the renderer when they differ from the ones
/// it used.
final class OutlineRowValues<ID: Hashable> {
  var badges: [ID: OutlineBadge?] = [:]
  var pins: [ID: Bool] = [:]
  var sizes: [ID: OutlineRowSizing] = [:]
  var contentKeys: [ID: AnyHashable?] = [:]
  var accessories: [ID: AnyView?] = [:]
  var hierarchyEligibility: [ID: Bool] = [:]

  /// Returns the remembered value of `id`, or asks for it with `make` and remembers it.
  func value<Value>(
    _ values: ReferenceWritableKeyPath<OutlineRowValues, [ID: Value]>, of id: ID,
    _ make: () -> Value
  ) -> Value {
    if let value = self[keyPath: values][id] { return value }
    let value = make()
    self[keyPath: values][id] = value
    return value
  }
}

/// The host's values of one row that the renderer itself uses: for the row's height, its drag
/// and keyboard actions, and its badge and accessory.
struct OutlineRowState: Equatable {
  var badge: OutlineBadge?
  var hasAccessory = false
  var isPinned = false
  var canMoveHierarchy = false
  var sizing = OutlineRowSizing.native
  /// The host's content key of a content-sized row.
  var contentKey: AnyHashable?
}

/// A row's values as the host has them now, with the accessory to show.
struct OutlineLiveRowValues {
  var state: OutlineRowState
  var accessory: AnyView?
}

/// Reads one row's values from the host in its body and shows the row with them.
///
/// SwiftUI tracks the host state the values depend on for this row alone, and runs the body again
/// when that state changes. `changed` receives the values when the row appears and whenever they
/// change, so the renderer can compare them with the ones it used and update.
struct OutlineRowValuesReader<Content: View>: View {
  let read: () -> OutlineLiveRowValues
  let changed: (@MainActor (OutlineRowState) -> Void)?
  @ViewBuilder let content: (OutlineLiveRowValues) -> Content

  var body: some View {
    let values = read()
    content(values)
      .onChange(of: values.state, initial: true) { _, state in changed?(state) }
  }
}

extension OutlineBehavior {
  /// Prepares the per-element values for one update: each is asked for once, when a renderer
  /// needs it, and remembered until the next update.
  func resolvingHostValues() -> Self {
    let values = OutlineRowValues<Element.ID>()
    var copy = resolvingBadges(values: values).resolvingPinnedRows(values: values)
      .resolvingRowSizingAndAccessories(values: values)
    copy.rowValues = values
    return copy
  }

  /// The row's values as the renderer uses them in this update; asks for those not asked for yet.
  /// Renderers call it when they show a row, so later readings compare against these values.
  func resolvedRowState(of element: Element) -> OutlineRowState {
    let canMoveHierarchy = canMoveHierarchy.map { canMove in
      rowValues?.value(\.hierarchyEligibility, of: element.id) { canMove(element) }
        ?? canMove(element)
    }
    return rowState(
      of: element, badge: badge.map { badge in { Self.visible(badge($0)) } },
      hasAccessory: (rowAccessory?(element) ?? nil) != nil,
      isPinned: isPinned, canMoveHierarchy: canMoveHierarchy ?? false, sizing: rowSizing,
      contentKey: rowContentKey)
  }

  /// The row's values as the host has them now. Call it in a row's body, where SwiftUI tracks
  /// the host state they depend on.
  func liveRowValues(of element: Element) -> OutlineLiveRowValues {
    let accessory = (liveRowAccessory ?? rowAccessory)?(element) ?? nil
    let state = rowState(
      of: element, badge: (liveBadge ?? badge).map { badge in { Self.visible(badge($0)) } },
      hasAccessory: accessory != nil, isPinned: liveIsPinned ?? isPinned,
      canMoveHierarchy: canMoveHierarchy?(element) ?? false, sizing: liveRowSizing ?? rowSizing,
      contentKey: liveRowContentKey ?? rowContentKey)
    return OutlineLiveRowValues(state: state, accessory: accessory)
  }

  private func rowState(
    of element: Element, badge: ((Element) -> OutlineBadge?)?, hasAccessory: Bool,
    isPinned: ((Element) -> Bool)?, canMoveHierarchy: Bool,
    sizing: ((Element) -> OutlineRowSizing)?, contentKey: ((Element) -> AnyHashable?)?
  ) -> OutlineRowState {
    let sizing = sizing?(element) ?? .native
    return OutlineRowState(
      badge: badge?(element), hasAccessory: hasAccessory, isPinned: isPinned?(element) ?? false,
      canMoveHierarchy: canMoveHierarchy, sizing: sizing,
      // Only content-sized rows are measured.
      contentKey: sizing == .native ? nil : contentKey?(element) ?? nil)
  }

  /// A badge to show: hidden badges count as none.
  static func visible(_ badge: OutlineBadge?) -> OutlineBadge? {
    badge?.isVisible == true ? badge : nil
  }
}
