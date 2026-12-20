import SwiftUI
import Testing

@testable import GMSnagNav

/// Row sizing and accessories as values: resolved once per SwiftUI body, native by default.
@MainActor
@Suite struct RowSizingTests {
  @Test func sizingAndAccessoriesResolveOncePerBody() {
    var visited: [String] = []
    var tall = "c"
    let outline = SnagOutline(sampleRoots, children: \.children) { Text($0.id) }
      .outlineRowSizing { item in
        visited.append(item.id)
        return item.id == tall ? .content(minimumHeight: 44) : .native
      }
      .outlineRowAccessory { item in
        if item.id == "c" { Text("Info") }
      }
    let first = outline.behavior.resolvingRowSizingAndAccessories()
    // Rows out of view never ask.
    #expect(visited.isEmpty)
    #expect(first.sizing(of: sampleRoots[2]) == .content(minimumHeight: 44))
    #expect(first.sizing(of: sampleRoots[0]) == .native)
    #expect(first.sizing(of: sampleRoots[0]) == .native)
    #expect(visited == ["c", "a"])
    #expect(first.rowAccessory?(sampleRoots[2]) != nil)
    tall = "a"
    // The values of an update stay as they were asked for; the next update asks again.
    #expect(first.sizing(of: sampleRoots[0]) == .native)
    #expect(first.liveRowValues(of: sampleRoots[0]).state.sizing == .content(minimumHeight: 44))
    let second = first.resolvingRowSizingAndAccessories()
    #expect(second.sizing(of: sampleRoots[0]) == .content(minimumHeight: 44))
  }

  @Test func rowsAreNativeWithoutSizing() {
    let outline = SnagOutline(sampleRoots, children: \.children) { Text($0.id) }
    let behavior = outline.behavior.resolvingRowSizingAndAccessories()
    #expect(behavior.sizing(of: sampleRoots[0]) == .native)
    #expect(behavior.rowAccessory == nil)
  }

  @Test func aSubtitleIsPartOfTheLabelsAccessibleText() {
    #expect(
      OutlineLabel("Plan", subtitle: "Customer A", systemImage: "doc").accessibilityText
        == "Plan, Customer A")
    #expect(OutlineLabel("Plan", systemImage: "doc").accessibilityText == "Plan")
    #expect(OutlineLabel("Plan", subtitle: "", systemImage: "doc").accessibilityText == "Plan")
  }
}
