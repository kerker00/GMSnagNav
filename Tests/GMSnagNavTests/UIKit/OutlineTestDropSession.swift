#if os(iOS)
  import UIKit

  @MainActor
  final class OutlineTestDropSession: NSObject, UIDropSession {
    var items: [UIDragItem] = []
    var allowsMoveOperation = true
    var isRestrictedToDraggingApplication = true
    var localDragSession: (any UIDragSession)?
    nonisolated let progress = Progress(totalUnitCount: 0)
    var progressIndicatorStyle = UIDropSessionProgressIndicatorStyle.none

    /// A drop session of a drag from this app, or with `local` false, from another app.
    init(local: Bool = true) {
      localDragSession = local ? OutlineTestDragSession() : nil
      super.init()
    }

    /// Where the drop session reports the finger, in every view.
    var location = CGPoint.zero

    func location(in view: UIView) -> CGPoint { location }
    func hasItemsConforming(toTypeIdentifiers typeIdentifiers: [String]) -> Bool { true }
    func canLoadObjects(ofClass aClass: any NSItemProviderReading.Type) -> Bool { false }
    func loadObjects(
      ofClass aClass: any NSItemProviderReading.Type,
      completion: @escaping ([any NSItemProviderReading]) -> Void
    ) -> Progress {
      completion([])
      return progress
    }
  }

  @MainActor
  final class OutlineTestDragSession: NSObject, UIDragSession {
    var items: [UIDragItem] = []
    var localContext: Any?
    var allowsMoveOperation = true
    var isRestrictedToDraggingApplication = true

    func location(in view: UIView) -> CGPoint { .zero }
    func hasItemsConforming(toTypeIdentifiers typeIdentifiers: [String]) -> Bool { true }
    func canLoadObjects(ofClass aClass: any NSItemProviderReading.Type) -> Bool { false }
  }

#endif
