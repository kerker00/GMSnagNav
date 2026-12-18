import SwiftUI

extension SnagOutline {
  /// Shows one summary image for a drag of rows, such as "3 Items", instead of an image of every
  /// dragged row.
  ///
  /// `preview` receives the dragged elements in display order when a drag starts, and again when
  /// the user adds rows to a running drag on iOS. Return `nil` to keep the platform's images of
  /// the rows for that drag. On iOS with a context menu from ``outlineContextMenu(_:)``, rows
  /// start drags through SwiftUI, which takes the preview before the drag: there `preview` is
  /// called whenever a draggable row is shown, with what a drag from it would carry, so keep it
  /// fast.
  ///
  /// ```swift
  /// .outlineDraggable()
  /// .outlineDragPreview { ids in
  ///   ids.count < 2 ? nil : Label("\(ids.count) Items", systemImage: "doc.on.doc")
  ///     .padding(8)
  ///     .background(.thickMaterial, in: .capsule)
  /// }
  /// ```
  ///
  /// The view is drawn into an image when the drag starts, with the outline's color scheme,
  /// locale and layout direction. It draws its own shape and background; space it leaves
  /// transparent stays transparent. On macOS the image follows the pointer from the first moment.
  /// On iOS the lifted row turns into the image once the finger moves.
  ///
  /// Apply this modifier directly to the `SnagOutline`, before any other view modifier.
  ///
  /// - Parameter preview: Builds the summary for the dragged elements, or returns `nil` for the
  ///   platform's images of the rows.
  public func outlineDragPreview<Preview: View>(
    _ preview: @escaping ([ID]) -> Preview?
  ) -> Self {
    var copy = self
    copy.behavior.dragPreview = { ids in preview(ids).map { AnyView($0) } }
    return copy
  }
}

/// Draws the host's summary of a drag into an image.
enum OutlineDragPreviewImage {
  /// The traits the image is drawn with, taken from the outline.
  struct Traits {
    var scale: CGFloat
    var colorScheme: ColorScheme
    var locale: Locale
    var layoutDirection: LayoutDirection
    var dynamicTypeSize: DynamicTypeSize?
  }

  /// Renders `preview` at the outline's traits; `nil` if SwiftUI draws no image.
  @MainActor static func render(_ preview: AnyView, traits: Traits) -> CGImage? {
    let content =
      preview
      .environment(\.colorScheme, traits.colorScheme)
      .environment(\.locale, traits.locale)
      .environment(\.layoutDirection, traits.layoutDirection)
      .transformEnvironment(\.dynamicTypeSize) { size in
        if let override = traits.dynamicTypeSize { size = override }
      }
    let renderer = ImageRenderer(content: content)
    renderer.scale = traits.scale
    guard let image = renderer.cgImage, image.width > 0, image.height > 0 else { return nil }
    return image
  }
}
