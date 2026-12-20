import SwiftUI

#if os(macOS)
  import AppKit
#endif

extension SnagOutline {
  /// Adds a search field that shows the elements matching the user's text.
  ///
  /// GMSnagNav decides where the field sits and how matches are shown; your app decides what
  /// matches, usually by name:
  ///
  /// ```swift
  /// SnagOutline(library.roots, children: \.children, selection: $selection) { item in
  ///   OutlineLabel(item.name, systemImage: item.systemImage)
  /// }
  /// .outlineSearch(text: $searchText, isPresented: $isSearching) { item, text in
  ///   item.name.localizedStandardContains(text)
  /// } title: { item in
  ///   item.name
  /// }
  /// ```
  ///
  /// The outline shows the field while `isPresented` is `true`. Bind it to a menu command with
  /// a keyboard shortcut, such as Shift-Command-F, to show and hide the field. When the field
  /// closes, the outline empties `text`. The text is trimmed of spaces and line breaks before
  /// matching; an empty text shows every element.
  ///
  /// - **In a tree** (macOS, and iOS in a regular width or without
  ///   ``outlineDrillDown(path:level:)``) the outline shows the matching elements together with
  ///   the containers that lead to them, expanded. Your expansion binding stays as it was; when
  ///   the search ends, the outline expands the containers above the selected elements, so they
  ///   stay in view. On macOS the field sits above the outline: Escape closes it, and Return
  ///   selects the first match. On iOS it is the navigation bar's search field.
  /// - **In a compact width with drill-down**, each level has its own search field in its
  ///   navigation bar, like the Files app. It searches the level's container and everything
  ///   below it; the first level searches the whole tree. Matches form one list, each with the
  ///   containers between the level and the match below its title: ``OutlineLabel`` shows
  ///   them as its subtitle, and custom row content reads them from
  ///   `EnvironmentValues.outlineSearchOrigin`. Tapping a container opens its level; tapping
  ///   another element selects it. Opening or closing a level ends the search.
  ///
  /// Dragging is off while the user searches. When nothing matches, the outline says so with
  /// `ContentUnavailableView.search(text:)`. Matching runs for every element on each update, so
  /// keep `matches` fast.
  ///
  /// Apply this modifier directly to the `SnagOutline`, before any other view modifier.
  ///
  /// - Parameters:
  ///   - text: The text the user searches for.
  ///   - isPresented: Whether the search field is shown.
  ///   - prompt: The placeholder of the field; GMSnagNav's "Search" when `nil`.
  ///   - matches: Whether an element matches the trimmed, non-empty text.
  ///   - title: The name of a container, shown in the origin of the matches inside it.
  public func outlineSearch(
    text: Binding<String>, isPresented: Binding<Bool>, prompt: String? = nil,
    matches: @escaping (Element, String) -> Bool, title: @escaping (Element) -> String
  ) -> Self {
    var copy = self
    copy.behavior.search = OutlineSearch(
      text: text, isPresented: isPresented, prompt: prompt, matches: matches, title: title)
    return copy
  }
}

extension EnvironmentValues {
  /// The containers between the searched level and a match, for rows of a compact search's
  /// results; `nil` elsewhere. ``OutlineLabel`` shows it as its subtitle when it has none.
  @Entry public var outlineSearchOrigin: String?
}

/// The search set by `outlineSearch(text:isPresented:prompt:matches:title:)`.
struct OutlineSearch<Element: Identifiable> {
  let text: Binding<String>
  let isPresented: Binding<Bool>
  let prompt: String?
  let matches: (Element, String) -> Bool
  let title: (Element) -> String

  /// The text that is matched; empty while nothing is searched.
  var query: String { text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines) }

  /// The match predicate for the current text, or `nil` while nothing is searched.
  var predicate: ((Element) -> Bool)? {
    let query = query
    guard !query.isEmpty else { return nil }
    return { matches($0, query) }
  }

  /// The origin of a compact search hit as one line.
  static func originText(_ origin: [String]) -> String? {
    origin.isEmpty ? nil : origin.joined(separator: " › ")
  }
}

/// A tree narrowed to the matches of a search and the containers that lead to them.
struct OutlineSearchTree<Element: Identifiable> {
  let tree: OutlineTree<Element>
  let matches: Set<Element.ID>
  let included: Set<Element.ID>

  init<Data: Sequence>(
    _ data: Data, children: @escaping (Element) -> [Element]?, full: OutlineTree<Element>,
    matching predicate: (Element) -> Bool
  ) where Data.Element == Element {
    let (matches, included) = full.searchInclusion(matching: predicate)
    self.matches = matches
    self.included = included
    tree = OutlineTree(
      data.filter { included.contains($0.id) },
      children: { children($0)?.filter { included.contains($0.id) } })
  }

  /// The first selectable match in display order, for Return in the search field.
  func firstMatch(selectable: (Element.ID) -> Bool) -> Element.ID? {
    var pending = Array(tree.roots.reversed())
    while let id = pending.popLast() {
      if matches.contains(id), selectable(id) { return id }
      pending.append(contentsOf: tree.children(of: id).reversed())
    }
    return nil
  }
}

/// Clears the search text when the field closes, resets the search's own expansion for a new
/// text, and reveals the selection in the whole tree when a tree search ends.
struct OutlineSearchLifecycle: ViewModifier {
  let query: String?
  let isPresented: Binding<Bool>?
  let text: Binding<String>?
  let newQuery: () -> Void
  let ended: () -> Void

  func body(content: Content) -> some View {
    content
      .onChange(of: isPresented?.wrappedValue ?? false) { _, shown in
        if !shown, let text, !text.wrappedValue.isEmpty { text.wrappedValue = "" }
      }
      .onChange(of: query ?? "") { old, new in
        newQuery()
        if new.isEmpty, !old.isEmpty { ended() }
      }
  }
}

extension OutlineBehavior {
  /// The behavior while search results are shown: no dragging.
  func searching() -> Self {
    var copy = self
    copy.canDrag = nil
    return copy
  }
}

/// The navigation bar's search field on iOS, for an outline with a search.
struct OutlineSearchable<Element: Identifiable>: ViewModifier {
  let search: OutlineSearch<Element>?
  @Environment(\.locale) private var locale

  func body(content: Content) -> some View {
    #if os(iOS)
      if let search {
        content.searchable(
          text: search.text, isPresented: search.isPresented,
          prompt: Text(verbatim: search.prompt ?? outlineLocalized("Search", locale: locale)))
      } else {
        content
      }
    #else
      content
    #endif
  }
}

/// Shows that nothing matches while a search finds nothing.
struct OutlineSearchEmpty: ViewModifier {
  let query: String?
  let isEmpty: Bool

  func body(content: Content) -> some View {
    content.overlay {
      if let query, !query.isEmpty, isEmpty {
        ContentUnavailableView.search(text: query)
          .allowsHitTesting(false)
      }
    }
  }
}

#if os(macOS)
  /// The search field above an outline on macOS.
  struct OutlineSearchField: NSViewRepresentable {
    @Binding var text: String
    @Binding var isPresented: Bool
    let prompt: String
    let submit: () -> Void

    func makeNSView(context: Context) -> FocusingSearchField {
      let field = FocusingSearchField()
      field.delegate = context.coordinator
      field.sendsSearchStringImmediately = true
      field.placeholderString = prompt
      field.setAccessibilityLabel(prompt)
      return field
    }

    func updateNSView(_ field: FocusingSearchField, context: Context) {
      context.coordinator.parent = self
      if field.stringValue != text { field.stringValue = text }
      field.placeholderString = prompt
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    @MainActor final class Coordinator: NSObject, NSSearchFieldDelegate {
      var parent: OutlineSearchField

      init(parent: OutlineSearchField) { self.parent = parent }

      func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSSearchField else { return }
        parent.text = field.stringValue
      }

      func control(
        _ control: NSControl, textView: NSTextView, doCommandBy selector: Selector
      ) -> Bool {
        switch selector {
        case #selector(NSResponder.cancelOperation(_:)):
          parent.isPresented = false
          return true
        case #selector(NSResponder.insertNewline(_:)):
          parent.submit()
          return true
        default:
          return false
        }
      }
    }

    /// Takes the keyboard focus once it is in a window, as a field that just opened should.
    final class FocusingSearchField: NSSearchField {
      override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        DispatchQueue.main.async { [weak self] in
          guard let self, self.window === window else { return }
          window.makeFirstResponder(self)
        }
      }
    }
  }
#endif
