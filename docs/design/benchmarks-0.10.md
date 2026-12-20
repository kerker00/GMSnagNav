# Measurement plan: large trees (0.10.0)

Status: **implemented in 0.10.0; L1 and L2 measured before and after the fixes, L3 on the Mac, in [`docs/benchmarks/0.10-baseline.md`](../benchmarks/0.10-baseline.md)** · Written: 2026-12-18 · Base: `main` at
`129a5f0` (0.9.0) · Review register: ARCH-005

0.10.0 should publish the tree sizes GMSnagNav has been measured with, instead of promising
one. The review register asks for a baseline before any optimization: measure first, set
budgets from the results, then optimize only where the numbers show a need. This document
says what to measure, how, on which hardware, and which decisions are needed first.

Not part of this step: optimizations, asynchronous loading (ARCH-006) and changes to the
public API. If the baseline shows a problem, each fix is planned separately.

## Questions the measurements answer

1. Up to which size do mounting, expanding and updating stay fast enough to feel immediate?
2. Where does the time go: in GMSnagNav's own work, in the native views, or in the host's
   closures?
3. How does the cost grow with the size and the shape of the tree, and does any step grow
   faster than the number of elements?
4. How much memory does a large tree take?

## Where cost is expected

From the code, not yet from measurements:

- `SnagOutline.body` builds an `OutlineTree` of the whole host tree on every update,
  collapsed descendants included, and resolves badges, pins, row sizing and hierarchy
  availability against it.
- The AppKit renderer diffs the old and new tree (`OutlineTree.changes(from:loaded:)`) and
  updates instantiated cells for the displayed rows.
- The UIKit renderer builds a section snapshot of the whole hierarchy
  (`sectionSnapshot(expanded:)`) and reconciles expansion against the applied items.
- Destination menus build a fresh tree per call; Move and Copy are separate calls.
- Drop resolution normalizes dragged identifiers with ancestor and index paths, and the
  pinned-prefix lookup scans siblings. Many selected sources and adverse shapes need their
  own cases.
- UIKit redraws the visible rows whenever the drop indicator changes.

## Three layers

| Layer | What runs | Where | Answers |
|---|---|---|---|
| **L1 Core** | `OutlineTree` indexing, `changes(from:loaded:)`, `visibleRows(expanded:)`, drop resolution with normalization and pins, destination tree building | Package test target, no UI | Pure package cost and how it grows |
| **L2 Renderer** | The AppKit and UIKit coordinators with a window-less `NSOutlineView` and a `UICollectionView`, as the existing coordinator tests use them | Package test target; macOS and iOS simulator | Cost including the native view's updates, without drawing |
| **L3 App** | The demo app with a generated library, drawn on screen | Demo on the Mac, a physical iPad and a physical iPhone, recorded with Instruments | What a user feels: time to the first frame, hitches while scrolling and dragging, memory |

L1 and L2 can repeat a step many times and count calls exactly. L3 is the only layer that
includes drawing and layout, so it alone can show hitches.

## Tree shapes and sizes

Sizes: **1,000, 10,000 and 50,000** elements. Every shape at every size, generated
deterministically from a seed, so every run measures the same tree.

| Shape | Structure | Why |
|---|---|---|
| Wide | All elements at the root level | Long sibling lists: insertion indices, pin prefix scans, sibling reversal |
| Deep | Chains, each element the only child of the one before | Depth: recursion, ancestor paths, reveal. A chain is capped at 10,000 levels, as in the existing deep-diff checks; 50,000 elements are five chains |
| Balanced | Every container has 10 children | Even spread across levels |
| Folders | Like a file system: folders hold 10 to 30 entries, 20 on average; a third of the entries on the first four levels are folders, the fifth level holds only files | Closest to Setzkit and PreCal |

Each shape is measured **mostly collapsed** (only the root level expanded) and **fully
expanded**. Wide has nothing to expand; Deep fully expanded at 10,000 levels shows 10,000
rows.

## Operations

| Operation | L1 | L2 | L3 |
|---|---|---|---|
| First mount: index, snapshot, first rows | ✓ | ✓ | ✓ time to first frame |
| Update with the same structure, such as a badge or name change | ✓ | ✓ | ✓ |
| Expand all, collapse all; expand one container with 1,000 children | ✓ visible rows | ✓ | ✓ |
| Select one row; select 1,000 rows | | ✓ | ✓ |
| Reverse the order of 1,000 siblings | ✓ diff | ✓ | |
| Move a container with 1,000 descendants to another parent | ✓ diff | ✓ | |
| Insert and delete 100 elements at once | ✓ diff | ✓ | |
| Build the Move to and Copy to menus | ✓ | | |
| Hover during a drag: 100 proposals over different rows, 1 and 1,000 dragged elements | ✓ resolution | ✓ validate path | ✓ hitches |
| Scroll from top to bottom of a fully expanded tree | | | ✓ hitches |

## Metrics

- **Time:** wall-clock time of each operation, with a warm-up run first and then 10 runs,
  reporting median and the slowest run. Measured in a release build: `swift test -c release
  -Xswiftc -enable-testing`, since the tests use `@testable import`.
- **Calls into the host:** how often `children`, row content, badges, `validate` and other
  host closures run per operation. Counted by the test's closures, exactly.
- **Main-thread stalls (L3):** hitches and hangs from Instruments, with signposts around
  GMSnagNav's update so the time can be attributed.
- **Memory (L3, and L2 where possible):** peak memory and allocations for mounting each size.

A timeout is reported as a timeout, never as a measured time.

## Harness

- **L1 and L2:** an opt-in Swift Testing suite in the existing test target. It runs only when
  the environment variable `GMSNAGNAV_BENCHMARK` names the sizes, for example
  `GMSNAGNAV_BENCHMARK=1000,10000`; otherwise every case is skipped, so normal test runs and
  CI are unaffected. Results go to a JSON file and a summary table in the log. An operation
  whose warm-up run takes longer than the time limit (10 s by default) is recorded as a
  timeout and not repeated. The generators are checked by ordinary fast tests that always run.

  ```sh
  GMSNAGNAV_BENCHMARK=all GMSNAGNAV_BENCHMARK_COMMIT=$(git rev-parse --short HEAD) \
    swift test -c release -Xswiftc -enable-testing --filter CoreBenchmarks
  ```

  Further variables: `GMSNAGNAV_BENCHMARK_SHAPES` (for example `folders,deep`),
  `GMSNAGNAV_BENCHMARK_OUTPUT` (a directory) and `GMSNAGNAV_BENCHMARK_LIMIT` (seconds).

  L2 is `RendererBenchmarks`: the AppKit renderer on macOS, the UIKit renderer in the iOS
  simulator. Every update goes through the same body pass as `SnagOutline.body`. Changes start
  from the original model, restored untimed before each run. Drag hovers go through
  `validateDrop` on AppKit and through `dropSessionDidUpdate` on UIKit, so the row positions
  and drop feedback are included. Spring-loading is off, so hovering cannot change the
  expansion. In the simulator, `xcodebuild test` passes the variables with the
  `TEST_RUNNER_` prefix, for example `TEST_RUNNER_GMSNAGNAV_BENCHMARK=all`, and
  `-configuration Release` with `ENABLE_TESTABILITY=YES`.
- **L3:** the demo gets a launch argument such as `-benchmark-library folders:10000` that
  replaces the sample library with a generated one, the same tree as in L1 and L2; append
  `:expanded` to open every folder at launch, for scrolling. It is not shown in the demo's
  menus. The demo's own model code is recursive, so the deep shape is recorded on the Mac
  only.
  GMSnagNav marks its update steps with `os_signpost` intervals, which cost nothing while no
  one is recording. Runs are recorded with `xctrace` (Time Profiler, Hitches, Allocations).

## Hardware

| Device | Layers | Note |
|---|---|---|
| MacBook Air (M2, 16 GB), macOS 27.2.1 | L1, L2, L3 | The owner's Mac (`Mac14,2`) |
| iPad Pro 11-inch (1st generation, `iPad8,1`), physical, iOS 26.7.4 | L3 | The oldest supported iOS major release, on 2018 hardware |
| iPhone 12 (`iPhone13,2`), physical, iOS 27.2 | L3 | The compact width with the drill-down layout, on 2020 hardware |
| iPad Pro 11-inch (M5) simulator, iOS 27.2 | L2 | Only to compare runs; simulator times are not published as limits |

Every result names the device, the OS, the build configuration and the GMSnagNav commit.

## Results and budgets

The baseline goes into `docs/benchmarks/0.10-baseline.md`: one table of medians per layer
and platform, by shape, size and operation. The raw JSON next to it keeps the slowest run and
the host calls of every operation. From it, the owner sets budgets.

Starting points for that decision, not yet budgets:
- Anything during a gesture, such as a drag hover or a selection: within one frame (16 ms at
  60 Hz).
- An update after a host change: under 100 ms at 10,000 elements.
- First mount: under 500 ms at 10,000 elements.

The README then names the sizes that meet the budgets on the named hardware, rather than
a general promise.

## Steps

1. Generators for the four shapes, and the opt-in L1 suite. Baseline for L1 on the Mac.
2. L2 suite for both renderers. Baseline on the Mac and in the simulator.
3. Demo launch argument and signposts. L3 recordings on the Mac, the physical iPad and the
   physical iPhone.
4. Baseline report, then the owner's decision on budgets and on which findings to fix.
5. Fixes as separate work, each measured before and after with the same cases.

Steps 1–3 add no public API and do not change behavior: the signposts and the demo argument
are invisible in normal use.

## Decisions (owner, 2026-12-18)

- **M1 — Sizes and shapes:** 1,000 / 10,000 / 50,000 elements in the four shapes above,
  collapsed and fully expanded.
- **M2 — Where L3 runs:** the Mac, the physical iPad and a physical iPhone. The iPhone adds
  the compact drill-down layout and a smaller device.
- **M3 — Where the harness lives:** an opt-in suite in the existing test target, skipped
  unless `GMSNAGNAV_BENCHMARK` is set.
- **M4 — Signposts in the library:** GMSnagNav keeps its `os_signpost` intervals in release
  builds. They cost nothing while not recorded, and let hosts such as Setzkit and PreCal be
  profiled later without a special build. Anyone who records a host app with Instruments can
  see the interval names.

## Decisions (owner, 2026-12-19)

- **M5 — Budgets:** at 10,000 elements on the Mac and the physical iPad, a drop hover stays
  within 16 ms per position with up to 1,000 dragged rows; an update after a host change,
  selection included, stays under 100 ms; the first mount and expanding all stay under
  500 ms. 50,000 elements get no budget: the README states the measured times. Deep chains
  beyond 1,000 levels get no time budget but must not crash.
- **M6 — Fixes for 0.10:** all seven fixes the baseline lists, the two larger ones included
  (resolving the behavior only for loaded rows, and applying snapshots per changed parent).
  Each is measured before and after with the same cases.
