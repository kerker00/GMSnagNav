#if os(macOS)
  import AppKit
  import SwiftUI
  import Testing

  @testable import GMSnagNav

  /// Expands a chain of 10,000 levels in the AppKit outline. Restoring the expansion of a
  /// subtree once nested one call per level and overflowed the stack.
  @MainActor
  @Suite struct DeepTreeTests {
    /// One element per level; each has the next level as its only child.
    struct Link: Identifiable {
      let id: Int
    }

    static let depth = 10_000

    var expansion: Set<Int> = []
    let scrollView = NSScrollView(frame: CGRect(x: 0, y: 0, width: 320, height: 640))
    let outlineView = SnagOutlineView(frame: CGRect(x: 0, y: 0, width: 320, height: 640))
    let coordinator = OutlineCoordinator<Link, Text>()

    init() {
      let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("column"))
      column.width = 300
      outlineView.addTableColumn(column)
      outlineView.outlineTableColumn = column
      // In a scroll view, AppKit creates cells only for the visible rows.
      scrollView.documentView = outlineView
      coordinator.attach(to: outlineView)
    }

    private mutating func update(expansion: Set<Int>) {
      self.expansion = expansion
      let depth = Self.depth
      coordinator.update(
        with: AppKitOutlineRenderer(
          tree: OutlineTree(
            [Link(id: 0)], children: { $0.id < depth - 1 ? [Link(id: $0.id + 1)] : nil }),
          selection: .none,
          expansion: .constant(expansion),
          behavior: OutlineBehavior(),
          appearance: OutlineAppearance(),
          springLoading: .disabled,
          rowContent: { Text(verbatim: "\($0.id)") }), layoutDirection: nil)
    }

    @Test mutating func showsADeepChainExpandedByTheHost() {
      update(expansion: Set(0..<Self.depth))
      #expect(outlineView.numberOfRows == Self.depth)
      update(expansion: [])
      #expect(outlineView.numberOfRows == 1)
    }

    @Test mutating func expandingTheRootRestoresTheExpandedChain() throws {
      // Every level but the root is expanded; opening the root shows all of them at once.
      update(expansion: Set(1..<Self.depth))
      #expect(outlineView.numberOfRows == 1)
      let root = try #require(outlineView.item(atRow: 0))
      outlineView.expandItem(root)
      #expect(outlineView.numberOfRows == Self.depth)
    }
  }
#endif
