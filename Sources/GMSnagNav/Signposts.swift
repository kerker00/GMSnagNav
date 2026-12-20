import os

/// Marks GMSnagNav's work for Instruments, so time in a host app can be attributed to it.
///
/// Intervals cost next to nothing while no one records them. To see them, record the host app
/// with the os_signpost instrument (for example in the Logging or the Animation Hitches
/// template) and look for the subsystem `net.grafixmafia.GMSnagNav`, category `Outline`:
///
/// - **Body:** building the tree snapshot and resolving badges, pins and row sizing in
///   `SnagOutline.body`.
/// - **Update:** a renderer applying a new snapshot, expansion and selection.
/// - **Structure:** the AppKit diff and its row changes; **Reload all rows** marks the fallback
///   for too many changes.
/// - **Snapshot:** the UIKit section snapshot and its application.
/// - **Drop hover:** answering one position during a drag; **Drop resolution** is the host's
///   validation when it is not cached.
/// - **Row frames:** UIKit's row positions, captured once per drag.
/// - **Destination menu:** building Move to or Copy to items.
///
/// The names describe GMSnagNav's steps only; no host data is recorded besides counts.
let outlineSignposter = OSSignposter(subsystem: "net.grafixmafia.GMSnagNav", category: "Outline")
