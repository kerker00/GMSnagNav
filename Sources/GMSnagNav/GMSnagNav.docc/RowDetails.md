# Row details and accessories

Show secondary text below a row's title, give such rows the height they need, and add controls
next to a row.

## Overview

Some rows need more than a title: a document opened from elsewhere may show its folder, and an
information button may open details without opening the document. GMSnagNav offers three
building blocks. Each stays optional; rows that use none of them keep their native look,
height and behavior.

```swift
SnagOutline(files, children: \.children, selection: $selection) { file in
  OutlineLabel(file.name, subtitle: file.folderName, systemImage: "doc")
}
.outlineRowSizing { file in
  file.folderName == nil ? .native : .content(minimumHeight: 44)
}
.outlineRowAccessory { file in
  Button("Show Info", systemImage: "info.circle") { info = file.id }
    .labelStyle(.iconOnly)
}
```

### Subtitles

``OutlineLabel/init(_:subtitle:systemImage:allowsWrapping:)`` places the subtitle below the
title, in the same text column and icon raster as single-line rows. It is smaller and secondary,
and follows the selection's high-contrast styles. Title and subtitle form one accessibility
element. By default both end in an ellipsis when they do not fit; on macOS a tooltip then shows
the whole text. Pass `allowsWrapping: true` where the cut-off part matters, such as text that
tells two rows apart. Accessibility text sizes always wrap.

### Row heights

``SnagOutline/outlineRowSizing(_:)`` decides per element. `.native` rows are unchanged.
`.content(minimumHeight:)` rows take the measured height of their content, at the width that
remains after indentation, disclosure, badges and accessories, and at least the minimum for the
whole row. On macOS the outline measures such rows again when their content, the column width
or the sidebar row size changes; other rows are not measured. On iOS the list sizes cells
itself; the minimum includes the cell's vertical margins.

### Accessories

``SnagOutline/outlineRowAccessory(_:)`` adds native controls at the trailing edge of a row,
after its badge. A click or tap on an accessory runs only its action: the row is not selected,
opened, expanded or dragged. On macOS the accessory has a view of its own that the outline
lets handle its clicks. The controls remain separate accessibility elements next to the row's
combined label. Label them in your app, and consider offering the same action as a named
accessibility action or menu item as well. Section headers show no accessory.
