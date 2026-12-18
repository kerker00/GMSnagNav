import SwiftUI

/// The demo's drag preview: the item's name for one item, the number of items for several.
struct DragSummary: View {
  let items: [LibraryItem]

  var body: some View {
    Label {
      Text(title).fontWeight(.semibold)
    } icon: {
      Image(systemName: items.count == 1 ? items[0].systemImage : "doc.on.doc")
    }
    .font(.body)
    .foregroundStyle(.white)
    .padding(.horizontal, 14)
    .padding(.vertical, 8)
    .background(Capsule().fill(Color.accentColor))
  }

  private var title: String {
    items.count == 1 ? items[0].name : "\(items.count) Items"
  }
}
