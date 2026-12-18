/// An element of a generated benchmark tree.
///
/// Like a host's model value, it is created afresh whenever the host's children closure runs.
/// `revision` changes with every update that keeps the structure, so values differ while the
/// identifiers and ordering stay the same.
struct BenchmarkElement: Identifiable, Hashable {
  let id: Int
  var revision = 0
}

/// The tree shapes of the 0.10 measurement plan (`docs/design/benchmarks-0.10.md`).
enum BenchmarkShape: String, CaseIterable, Codable {
  /// All elements at the root level.
  case wide
  /// Chains in which each element is the only child of the one before, capped at
  /// ``BenchmarkTree/maximumDepth`` levels; larger sizes use several chains.
  case deep
  /// Every container has 10 children, filled level by level.
  case balanced
  /// Like a file system: folders hold 10 to 30 entries, 20 on average. A third of the entries
  /// on the first four levels are folders; the fifth level holds only files. Filled level by
  /// level, with more root folders when needed; folders left over when the size is reached
  /// stay empty.
  case folders
}

/// A host-like model of a generated tree, stored as identifier tables.
///
/// Generation is deterministic: the same shape and size always produce the same tree, so every
/// run measures the same work.
struct BenchmarkTree {
  /// The deepest chain the deep shape builds, as in the deep-diff checks.
  static let maximumDepth = 10_000

  private(set) var roots: [Int] = []
  /// The children of every container, including empty ones. Leaves have no entry.
  private(set) var children: [Int: [Int]] = [:]
  private(set) var count = 0
  private(set) var revision = 0
  private var nextID = 0

  // MARK: Host closures

  var rootElements: [BenchmarkElement] { elements(roots) }

  func childElements(of element: BenchmarkElement) -> [BenchmarkElement]? {
    children[element.id].map(elements)
  }

  private func elements(_ ids: [Int]) -> [BenchmarkElement] {
    ids.map { BenchmarkElement(id: $0, revision: revision) }
  }

  // MARK: Queries

  /// Every identifier in display order, as if every container were expanded.
  func preorder() -> [Int] {
    var result: [Int] = []
    result.reserveCapacity(count)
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

  /// Every container, in display order.
  func containers() -> [Int] { preorder().filter { children[$0] != nil } }

  /// The parent of every non-root element.
  func parents() -> [Int: Int] {
    var result: [Int: Int] = [:]
    for (parent, kids) in children {
      for kid in kids { result[kid] = parent }
    }
    return result
  }

  /// The number of descendants of every container.
  func descendantCounts() -> [Int: Int] {
    var result: [Int: Int] = [:]
    for id in preorder().reversed() {
      guard let kids = children[id] else { continue }
      result[id] = kids.reduce(kids.count) { $0 + (result[$1] ?? 0) }
    }
    return result
  }

  /// The depth of every element; root elements have a depth of `0`.
  func depths() -> [Int: Int] {
    var result: [Int: Int] = [:]
    var stack = roots.map { ($0, 0) }
    while let (id, depth) = stack.popLast() {
      result[id] = depth
      for kid in children[id] ?? [] { stack.append((kid, depth + 1)) }
    }
    return result
  }

  /// The deepest level in the tree; root elements have a depth of `0`.
  func maximumDepth() -> Int { depths().values.max() ?? 0 }

  // MARK: Generation

  init(shape: BenchmarkShape, size: Int, seed: UInt64 = 0x5EED_0010) {
    precondition(size > 0)
    switch shape {
    case .wide: roots = (0..<size).map { _ in makeID() }
    case .deep: buildChains(size)
    case .balanced: buildBalanced(size)
    case .folders:
      var generator = SplitMix64(seed: seed)
      buildFolders(size, using: &generator)
    }
  }

  private mutating func makeID() -> Int {
    defer {
      nextID += 1
      count += 1
    }
    return nextID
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
    // Folders may appear down to depth 3, so their contents reach depth 4: five levels.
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
        // Every folder is full: start another root folder.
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

  // MARK: Changes

  /// A copy whose element values change while the structure stays the same.
  func updatingValues() -> Self {
    var copy = self
    copy.revision += 1
    return copy
  }

  /// A copy in which the first elements of the longest sibling list appear in reverse order.
  ///
  /// - Returns: The copy, and how many siblings were reversed.
  func reversingSiblings(upTo limit: Int) -> (tree: Self, reversed: Int) {
    var copy = self
    let longest = children.max { $0.value.count < $1.value.count }
    if let longest, longest.value.count > roots.count {
      let reversed = min(limit, longest.value.count)
      copy.children[longest.key, default: []][..<reversed].reverse()
      return (copy, reversed)
    }
    let reversed = min(limit, roots.count)
    copy.roots[..<reversed].reverse()
    return (copy, reversed)
  }

  /// A copy in which the container with the number of descendants closest to `target` moves
  /// to the end of the root level, or into the last other root container if it is a root.
  ///
  /// - Returns: The copy and the number of descendants moved, or `nil` without such a container.
  func movingSubtree(closestTo target: Int) -> (tree: Self, descendants: Int)? {
    let counts = descendantCounts().filter { $0.value > 0 }
    guard
      let (id, descendants) = counts.min(by: {
        abs($0.value - target) == abs($1.value - target)
          ? $0.key < $1.key : abs($0.value - target) < abs($1.value - target)
      })
    else { return nil }
    var copy = self
    if let parent = parents()[id] {
      copy.children[parent, default: []].removeAll { $0 == id }
      copy.roots.append(id)
    } else {
      guard let destination = roots.last(where: { $0 != id && children[$0] != nil })
      else { return nil }
      copy.roots.removeAll { $0 == id }
      copy.children[destination, default: []].append(id)
    }
    return (copy, descendants)
  }

  /// A copy with `amount` leaves removed and `amount` new leaves inserted, both spread evenly
  /// over the tree in display order.
  func insertingAndDeleting(_ amount: Int) -> Self {
    var copy = self
    let parents = parents()
    let leaves = preorder().filter { children[$0] == nil }
    if leaves.count >= amount {
      let removedStride = leaves.count / amount
      let removed = Set(
        stride(from: 0, to: leaves.count, by: removedStride).prefix(amount).map { leaves[$0] })
      copy.roots.removeAll(where: removed.contains)
      for parent in Set(removed.compactMap { parents[$0] }) {
        copy.children[parent, default: []].removeAll(where: removed.contains)
      }
    } else if let tail = descendantCounts().filter({ $0.value == amount - 1 }).keys.min(),
      let parent = parents[tail]
    {
      // Chains have too few leaves: cut off the last `amount` elements of the first chain.
      copy.children[parent] = []
    } else {
      preconditionFailure("No \(amount) elements to delete")
    }
    copy.count -= amount

    // Insert into the middle of each chosen container, or of the root level.
    let destinations = copy.containers()
    for index in 0..<amount {
      let id = copy.makeID()
      if destinations.isEmpty {
        copy.roots.insert(id, at: copy.roots.count / 2)
      } else {
        let parent = destinations[index * destinations.count / amount]
        let middle = (copy.children[parent]?.count ?? 0) / 2
        copy.children[parent, default: []].insert(id, at: middle)
      }
    }
    return copy
  }
}

/// A small, fast, seedable random number generator, so generated trees never change.
struct SplitMix64: RandomNumberGenerator {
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
