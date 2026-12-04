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
    let tree = OutlineTree(sampleRoots, children: \.children)
    let first = outline.behavior.resolvingRowSizingAndAccessories(in: tree)
    #expect(visited.count == tree.count)
    #expect(first.sizing(of: sampleRoots[2]) == .content(minimumHeight: 44))
    #expect(first.sizing(of: sampleRoots[0]) == .native)
    #expect(first.rowAccessory?(sampleRoots[2]) != nil)
    tall = "a"
    // A resolved renderer is a consistent snapshot; the next body gets new values.
    #expect(first.sizing(of: sampleRoots[0]) == .native)
    let second = outline.behavior.resolvingRowSizingAndAccessories(in: tree)
    #expect(second.sizing(of: sampleRoots[0]) == .content(minimumHeight: 44))
  }

  @Test func rowsAreNativeWithoutSizing() {
    let outline = SnagOutline(sampleRoots, children: \.children) { Text($0.id) }
    let tree = OutlineTree(sampleRoots, children: \.children)
    let behavior = outline.behavior.resolvingRowSizingAndAccessories(in: tree)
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
