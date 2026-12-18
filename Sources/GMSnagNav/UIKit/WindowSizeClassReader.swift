#if os(iOS)
  import SwiftUI
  import UIKit

  /// Reports whether the outline's window has a compact horizontal size class.
  ///
  /// The environment's size class does not answer this: a `NavigationSplitView` gives its sidebar
  /// column a compact size class on iPad too, beside the detail. The window's size class is
  /// compact exactly when the split view collapses into one stack: on iPhone, and on iPad in
  /// Slide Over or a narrow Split View.
  struct WindowSizeClassReader: UIViewRepresentable {
    @Binding var isCompact: Bool?

    func makeUIView(context: Context) -> ProbeView {
      let view = ProbeView()
      view.onChange = { isCompact = $0 }
      return view
    }

    func updateUIView(_ view: ProbeView, context: Context) {
      view.onChange = { isCompact = $0 }
    }

    /// The best guess before the outline has a window: the size class of the app's active scene.
    @MainActor static var initialGuess: Bool {
      let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      let scene =
        scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
      guard let scene else { return UIDevice.current.userInterfaceIdiom == .phone }
      return scene.traitCollection.horizontalSizeClass == .compact
    }

    /// An invisible view that follows its window's horizontal size class.
    final class ProbeView: UIView {
      var onChange: ((Bool) -> Void)?
      private var registration: (any UITraitChangeRegistration)?
      private weak var observedWindow: UIWindow?
      private var reported: Bool?

      override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
      }

      required init?(coder: NSCoder) { nil }

      override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window !== observedWindow else { return }
        if let registration, let observedWindow {
          observedWindow.unregisterForTraitChanges(registration)
        }
        registration = nil
        observedWindow = window
        guard let window else { return }
        report(window.traitCollection)
        registration = window.registerForTraitChanges([UITraitHorizontalSizeClass.self]) {
          [weak self] (window: UIWindow, _) in
          self?.report(window.traitCollection)
        }
      }

      private func report(_ traits: UITraitCollection) {
        let isCompact = traits.horizontalSizeClass == .compact
        guard isCompact != reported else { return }
        reported = isCompact
        // Not during SwiftUI's update of the view hierarchy.
        DispatchQueue.main.async { [weak self] in self?.onChange?(isCompact) }
      }
    }
  }
#endif
