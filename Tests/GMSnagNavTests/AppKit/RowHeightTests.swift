#if os(macOS)
  import AppKit
  import SwiftUI
  import Testing

  @testable import GMSnagNav

  /// Content-sized rows in a real `NSOutlineView`: native rows keep their height, content rows
  /// grow with their content and their minimum covers the whole row.
  @MainActor
  @Suite struct RowHeightTests {
    final class Host {
      var roots: [TestItem] = [.leaf("plain"), .leaf("detail"), .leaf("long")]
      var sizing: (TestItem) -> OutlineRowSizing = { _ in .native }
      var accessory: ((TestItem) -> AnyView?)?
      var subtitle: (TestItem) -> String? = { _ in nil }
      var wraps = false
      /// Whether the host names its rows' content key.
      var usesContentKey = false
    }

    let host = Host()
    let outlineView = SnagOutlineView()
    let coordinator = OutlineCoordinator<TestItem, OutlineLabel>()
    let window: NSWindow

    init() {
      let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("column"))
      outlineView.addTableColumn(column)
      outlineView.outlineTableColumn = column
      outlineView.style = .sourceList
      outlineView.frame = CGRect(x: 0, y: 0, width: 240, height: 400)
      column.width = 240
      window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 240, height: 400), styleMask: [],
        backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.contentView = outlineView
      coordinator.attach(to: outlineView)
    }

    private func update() {
      let host = host
      var behavior = OutlineBehavior<TestItem>()
      behavior.rowSizing = host.sizing
      behavior.rowAccessory = host.accessory
      if host.usesContentKey {
        behavior.rowContentKey = { [$0.id, host.subtitle($0)] }
      }
      behavior = behavior.resolvingRowSizingAndAccessories(
        in: OutlineTree(host.roots, children: \.children))
      coordinator.update(
        with: AppKitOutlineRenderer(
          tree: OutlineTree(host.roots, children: \.children),
          selection: .single(.constant(nil)),
          expansion: .constant([]),
          behavior: behavior,
          appearance: OutlineAppearance(),
          rowContent: {
            OutlineLabel(
              $0.id == "long" ? String(repeating: "Long title ", count: 12) : $0.id,
              subtitle: host.subtitle($0), systemImage: "doc", allowsWrapping: host.wraps)
          }))
      outlineView.layoutSubtreeIfNeeded()
    }

    private func height(_ row: Int) -> CGFloat { outlineView.rect(ofRow: row).height }

    @Test func nativeRowsKeepTheNativeHeight() {
      update()
      let native = outlineView.rowHeight + outlineView.intercellSpacing.height
      #expect((0..<3).allSatisfy { height($0) == native })
      host.sizing = { $0.id == "detail" ? .content(minimumHeight: 44) : .native }
      host.subtitle = { $0.id == "detail" ? "Customer A" : nil }
      update()
      #expect(height(0) == native, "a native row stays unchanged next to a content row")
      #expect(height(1) == 44, "the minimum covers the whole row, including the spacing")
    }

    @Test func contentRowsGrowWithWrappedText() {
      host.sizing = { _ in .content(minimumHeight: 44) }
      host.subtitle = { _ in "Customer A › Notes" }
      host.wraps = true
      update()
      #expect(height(1) == 44)
      #expect(height(2) > 60, "a wrapping title makes its row taller (\(height(2)))")
      // A wider outline needs fewer lines: the row is measured again for its new width.
      let narrow = height(2)
      window.setContentSize(CGSize(width: 600, height: 400))
      outlineView.frame.size.width = 600
      outlineView.tableColumns[0].width = 600
      outlineView.layoutSubtreeIfNeeded()
      outlineView.layoutSubtreeIfNeeded()
      #expect(height(2) < narrow, "measured again after the width changed (\(height(2)))")
    }

    @Test func contentChangesAreMeasuredAgain() {
      host.sizing = { _ in .content(minimumHeight: 30) }
      update()
      let single = height(1)
      host.subtitle = { $0.id == "detail" ? "Customer A" : nil }
      update()
      #expect(height(1) > single, "a new subtitle makes the row taller")
    }

    @Test func accessoryViewsTakeTheirClicksAndRowsDoNot() throws {
      host.accessory = { item in
        item.id == "detail" ? AnyView(Button("Info") {}.buttonStyle(.borderless)) : nil
      }
      update()
      let cell = try #require(outlineView.view(atColumn: 0, row: 1, makeIfNecessary: false))
      func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
      let accessory = try #require(all(cell).first { $0 is OutlineAccessoryHostingView })
      #expect(outlineView.validateProposedFirstResponder(accessory, for: nil))
      let insideAccessory = accessory.subviews.allSatisfy { $0.isInOutlineAccessory }
      #expect(insideAccessory)
      let plain = try #require(outlineView.view(atColumn: 0, row: 0, makeIfNecessary: false))
      #expect(!all(plain).contains { $0 is OutlineAccessoryHostingView }, "no accessory, no host")
      #expect(!plain.isInOutlineAccessory)
    }

    @Test func reusedCellsFollowTheirNewElement() {
      host.sizing = { $0.id == "detail" ? .content(minimumHeight: 50) : .native }
      host.subtitle = { $0.id == "detail" ? "Customer A" : nil }
      update()
      #expect(height(1) == 50)
      host.roots = [.leaf("detail"), .leaf("plain")]
      update()
      #expect(height(0) == 50)
      #expect(height(1) == outlineView.rowHeight + outlineView.intercellSpacing.height)
    }

    @Test func unchangedRowsWithAContentKeyAreNotMeasuredAgain() {
      host.sizing = { _ in .content(minimumHeight: 30) }
      host.subtitle = { $0.id == "detail" ? "Customer A" : nil }
      host.usesContentKey = true
      update()
      let measured = coordinator.measurementCount
      #expect(measured >= 3)
      // The host's view updates for reasons of its own: nothing in the outline changed.
      update()
      update()
      #expect(coordinator.measurementCount == measured)
    }

    @Test func aChangedContentKeyMeasuresOnlyItsRow() {
      host.sizing = { _ in .content(minimumHeight: 30) }
      host.usesContentKey = true
      update()
      let single = height(1)
      let measured = coordinator.measurementCount
      host.subtitle = { $0.id == "detail" ? "Customer A" : nil }
      update()
      #expect(coordinator.measurementCount == measured + 1)
      #expect(height(1) > single, "the new subtitle makes the row taller")
    }

    @Test func widthAndRowSizeStillMeasureRowsWithAContentKey() {
      host.sizing = { _ in .content(minimumHeight: 44) }
      host.subtitle = { _ in "Customer A › Notes" }
      host.wraps = true
      host.usesContentKey = true
      update()
      let narrow = height(2)
      window.setContentSize(CGSize(width: 600, height: 400))
      outlineView.frame.size.width = 600
      outlineView.tableColumns[0].width = 600
      outlineView.layoutSubtreeIfNeeded()
      outlineView.layoutSubtreeIfNeeded()
      #expect(height(2) < narrow, "measured again after the width changed (\(height(2)))")

      let measured = coordinator.measurementCount
      outlineView.rowSizeStyle = .large
      update()
      #expect(coordinator.measurementCount > measured, "a larger row size measures rows again")
    }

    @Test func rowsWithoutAContentKeyAreMeasuredOnEveryUpdate() {
      host.sizing = { _ in .content(minimumHeight: 30) }
      update()
      let measured = coordinator.measurementCount
      update()
      #expect(coordinator.measurementCount == measured + 3)
    }
  }
#endif
