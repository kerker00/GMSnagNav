import SwiftUI
import Testing

@testable import GMSnagNav

#if os(macOS)
  import AppKit
#else
  import UIKit
#endif

/// Titles of rows with different symbols start at the same position (issue #69): the icon of an
/// `OutlineLabel` takes a column of fixed width, whatever the symbol's own width.
@MainActor
@Suite struct OutlineLabelLayoutTests {
  private func width<Content: View>(of view: Content) -> CGFloat {
    #if os(macOS)
      NSHostingView(rootView: view).fittingSize.width
    #else
      UIHostingController(rootView: view).sizeThatFits(
        in: CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
      ).width
    #endif
  }

  @Test func commonSidebarSymbolsShareOneIconColumn() {
    let symbols = ["folder", "doc.text", "doc", "tray", "star", "clock", "trash"]
    let widths = symbols.map {
      width(of: OutlineLabelIcon(systemImage: $0, width: OutlineLabel.iconColumnWidth))
    }
    #expect(Set(widths).count == 1)
    #expect(widths.first == OutlineLabel.iconColumnWidth)
  }

  @Test func symbolsOfDifferentWidthsActuallyDifferWithoutTheColumn() {
    // Guards the test above: the symbols it compares are not all the same width by themselves.
    #expect(width(of: Image(systemName: "folder")) != width(of: Image(systemName: "doc.text")))
  }

  @Test func labelsWithDifferentSymbolsAndTheSameTitleHaveTheSameWidth() {
    #expect(
      width(of: OutlineLabel("Notes", systemImage: "folder"))
        == width(of: OutlineLabel("Notes", systemImage: "doc.text")))
  }

  @Test func aSymbolWiderThanTheColumnWidensIt() {
    let wide = width(of: OutlineLabelIcon(systemImage: "rectangle.split.3x1", width: 4))
    #expect(wide > 4)
  }
}
