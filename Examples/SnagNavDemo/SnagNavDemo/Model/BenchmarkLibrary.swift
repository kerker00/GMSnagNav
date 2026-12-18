import Foundation

/// A generated library for measuring large trees with Instruments (0.10 measurement plan, L3).
///
/// Start the demo with `-benchmark-library <shape>:<size>`, optionally followed by `:expanded`,
/// for example `-benchmark-library folders:10000:expanded`. The shapes and their generation
/// match the package's benchmark trees in `Tests/GMSnagNavTests/Benchmarks/BenchmarkTree.swift`,
/// so the same tree is measured in every layer; keep the two in step.
///
/// The demo's own model code walks the tree recursively, so very deep chains suit the Mac
/// better than iOS, whose main thread has a smaller stack.
struct BenchmarkLibrary {
  enum Shape: String {
    case wide, deep, balanced, folders
  }

  let shape: Shape
  let size: Int
  let startsExpanded: Bool

  /// The library requested at launch, if any.
  static let requested: BenchmarkLibrary? = {
    guard let value = UserDefaults.standard.string(forKey: "benchmark-library") else {
      return nil
    }
    let parts = value.split(separator: ":")
    guard parts.count >= 2, let shape = Shape(rawValue: String(parts[0])),
      let size = Int(parts[1]), size > 0
    else { return nil }
    return BenchmarkLibrary(
      shape: shape, size: size, startsExpanded: parts.dropFirst(2).contains("expanded"))
  }()

  /// The generated items and, if requested, every folder to expand.
  func make() -> (roots: [LibraryItem], expansion: Set<LibraryItem.ID>) {
    let table = BenchmarkTable(shape: shape, size: size)
    // Build bottom-up without recursion, so deep chains need no deep call stack here.
    var items: [Int: LibraryItem] = [:]
    var folders: Set<LibraryItem.ID> = []
    for id in table.preorder().reversed() {
      if let children = table.children[id] {
        let item = LibraryItem.folder("Folder \(id)", children.compactMap { items[$0] })
        folders.insert(item.id)
        items[id] = item
      } else {
        items[id] = .document("Document \(id)")
      }
      for child in table.children[id] ?? [] { items[child] = nil }
    }
    return (table.roots.compactMap { items[$0] }, startsExpanded ? folders : [])
  }
}

/// The generated structure: identifiers and the children of every container.
private struct BenchmarkTable {
  static let maximumDepth = 10_000

  private(set) var roots: [Int] = []
  private(set) var children: [Int: [Int]] = [:]
  private var count = 0

  init(shape: BenchmarkLibrary.Shape, size: Int, seed: UInt64 = 0x5EED_0010) {
    switch shape {
    case .wide: roots = (0..<size).map { _ in makeID() }
    case .deep: buildChains(size)
    case .balanced: buildBalanced(size)
    case .folders:
      var generator = SplitMix64(seed: seed)
      buildFolders(size, using: &generator)
    }
  }

  func preorder() -> [Int] {
    var result: [Int] = []
    var stack = [roots[...]]
    while let top = stack.indices.last {
      guard let id = stack[top].popFirst() else {
        stack.removeLast()
        continue
      }
      result.append(id)
      if let kids = children[id], !kids.isEmpty { stack.append(kids[...]) }
    }
    return result
  }

  private mutating func makeID() -> Int {
    defer { count += 1 }
    return count
  }

  private mutating func buildChains(_ size: Int) {
    var remaining = size
    while remaining > 0 {
      let length = min(remaining, Self.maximumDepth)
      var parent = makeID()
      roots.append(parent)
      for _ in 1..<length {
        let child = makeID()
        children[parent] = [child]
        parent = child
      }
      remaining -= length
    }
  }

  private mutating func buildBalanced(_ size: Int) {
    roots = (0..<min(10, size)).map { _ in makeID() }
    var queue = roots[...]
    while count < size, let parent = queue.popFirst() {
      let kids = (0..<min(10, size - count)).map { _ in makeID() }
      children[parent] = kids
      queue.append(contentsOf: kids)
    }
  }

  private mutating func buildFolders(_ size: Int, using generator: inout SplitMix64) {
    let deepestFolder = 3
    var queue: [(id: Int, depth: Int)] = []
    var position = 0

    func makeElement(depth: Int, generator: inout SplitMix64) -> Int {
      let id = makeID()
      if depth <= deepestFolder, generator.next() % 3 == 0 {
        children[id] = []
        queue.append((id, depth))
      }
      return id
    }

    for _ in 0..<min(20, size) {
      roots.append(makeElement(depth: 0, generator: &generator))
    }
    while count < size {
      guard position < queue.count else {
        let id = makeID()
        roots.append(id)
        children[id] = []
        queue.append((id, 0))
        continue
      }
      let folder = queue[position]
      position += 1
      let wanted = 10 + Int(generator.next() % 21)
      let kids = (0..<min(wanted, size - count)).map { _ in
        makeElement(depth: folder.depth + 1, generator: &generator)
      }
      children[folder.id] = kids
    }
  }
}

private struct SplitMix64: RandomNumberGenerator {
  private var state: UInt64

  init(seed: UInt64) { state = seed }

  mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var z = state
    z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
    z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
    return z ^ (z >> 31)
  }
}
