import Foundation

/// The opt-in configuration of a benchmark run, read from the environment.
///
/// Benchmarks run only when `GMSNAGNAV_BENCHMARK` names the sizes, for example
/// `GMSNAGNAV_BENCHMARK=1000,10000`, or `all` for 1,000, 10,000 and 50,000 elements. Otherwise
/// every benchmark is skipped, so normal test runs and CI are unaffected.
///
/// Optional variables:
/// - `GMSNAGNAV_BENCHMARK_SHAPES`: shapes to run, for example `folders,deep`; all by default.
/// - `GMSNAGNAV_BENCHMARK_OUTPUT`: a directory for the JSON results; the temporary directory by
///   default.
/// - `GMSNAGNAV_BENCHMARK_COMMIT`: the commit being measured, recorded with the results.
/// - `GMSNAGNAV_BENCHMARK_LIMIT`: seconds one operation may take before it counts as a timeout;
///   10 by default.
struct BenchmarkConfiguration: Sendable {
  static let defaultSizes = [1_000, 10_000, 50_000]

  let sizes: [Int]
  let shapes: [BenchmarkShape]
  let outputDirectory: URL
  let commit: String?
  let limit: Duration

  /// The configuration of this process, or `nil` if benchmarks are not requested.
  static let current: BenchmarkConfiguration? = {
    let environment = ProcessInfo.processInfo.environment
    guard let value = environment["GMSNAGNAV_BENCHMARK"], !value.isEmpty else { return nil }
    let sizes =
      value == "all"
      ? defaultSizes
      : value.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
    guard !sizes.isEmpty else { return nil }
    let shapes =
      environment["GMSNAGNAV_BENCHMARK_SHAPES"].map {
        $0.split(separator: ",").compactMap { BenchmarkShape(rawValue: String($0)) }
      } ?? BenchmarkShape.allCases
    let output =
      environment["GMSNAGNAV_BENCHMARK_OUTPUT"].map {
        URL(filePath: $0, directoryHint: .isDirectory)
      }
      ?? FileManager.default.temporaryDirectory
    let limit = environment["GMSNAGNAV_BENCHMARK_LIMIT"].flatMap(Double.init) ?? 10
    return BenchmarkConfiguration(
      sizes: sizes.sorted(), shapes: shapes, outputDirectory: output,
      commit: environment["GMSNAGNAV_BENCHMARK_COMMIT"], limit: .seconds(limit))
  }()

  static var isEnabled: Bool { current != nil }
}

/// Counts how often the benchmark's host closures run.
final class HostCalls {
  private(set) var counts: [String: Int] = [:]

  func record(_ name: String) { counts[name, default: 0] += 1 }
  func reset() { counts.removeAll(keepingCapacity: true) }
}

/// One measured operation.
struct BenchmarkRecord: Codable {
  let shape: BenchmarkShape
  let size: Int
  /// `collapsed` (only the root level), `expanded` (every container), or `any` when the
  /// operation does not depend on the expansion.
  let expansion: String
  let operation: String
  /// The median of the measured runs, in milliseconds; `nil` for a timeout.
  let medianMilliseconds: Double?
  /// The slowest measured run, in milliseconds; `nil` for a timeout.
  let slowestMilliseconds: Double?
  let runs: Int
  let timedOut: Bool
  /// Host closure calls during one run.
  let hostCalls: [String: Int]
  /// What the operation worked on, when it differs from the plan, such as a shorter sibling list.
  let note: String?
}

/// Collects measurements and writes them as JSON and as a Markdown table.
final class BenchmarkRun {
  let layer: String
  let configuration: BenchmarkConfiguration
  private(set) var records: [BenchmarkRecord] = []

  /// Measured runs after the warm-up.
  static let runs = 10

  init(layer: String, configuration: BenchmarkConfiguration) {
    self.layer = layer
    self.configuration = configuration
    // Show progress line by line, also when the output goes to a file.
    setvbuf(stdout, nil, _IOLBF, 0)
  }

  /// Runs `operation` once to warm up and then ``runs`` times, and records the median and the
  /// slowest run.
  ///
  /// `prepare` runs before and `finish` after every run, both untimed, for example to restore
  /// the state an update starts from. If the warm-up takes longer than the configuration's
  /// limit, the operation is recorded as a timeout and not repeated. Host calls are counted
  /// during the last run.
  func measure<Result>(
    _ operation: String, shape: BenchmarkShape, size: Int, expansion: String = "any",
    calls: HostCalls, note: String? = nil, prepare: () -> Void = {}, finish: () -> Void = {},
    _ body: () -> Result
  ) {
    let clock = ContinuousClock()
    var counts: [String: Int] = [:]
    func timed() -> Duration {
      // A test runs without a run loop turn between operations: drain what each run
      // autoreleases, as an app's run loop would, so native views do not pile up.
      autoreleasepool {
        prepare()
        calls.reset()
        let duration = clock.measure { blackHole(body()) }
        counts = calls.counts
        finish()
        return duration
      }
    }
    guard timed() <= configuration.limit else {
      append(
        BenchmarkRecord(
          shape: shape, size: size, expansion: expansion, operation: operation,
          medianMilliseconds: nil, slowestMilliseconds: nil, runs: 0, timedOut: true,
          hostCalls: counts, note: note))
      return
    }
    let durations = (0..<Self.runs).map { _ in timed() }.sorted()
    append(
      BenchmarkRecord(
        shape: shape, size: size, expansion: expansion, operation: operation,
        medianMilliseconds: durations[durations.count / 2].milliseconds,
        slowestMilliseconds: durations[durations.count - 1].milliseconds, runs: durations.count,
        timedOut: false, hostCalls: counts, note: note))
  }

  /// Records an operation that does not apply to a shape.
  func skip(
    _ operation: String, shape: BenchmarkShape, size: Int, expansion: String = "any",
    note: String
  ) {
    append(
      BenchmarkRecord(
        shape: shape, size: size, expansion: expansion, operation: operation,
        medianMilliseconds: nil, slowestMilliseconds: nil, runs: 0, timedOut: false,
        hostCalls: [:], note: note))
  }

  private func append(_ record: BenchmarkRecord) {
    records.append(record)
    print("[benchmark] \(Self.row(record))")
  }

  // MARK: Output

  private struct Report: Codable {
    let layer: String
    let platform: String
    let device: String
    let operatingSystem: String
    let configuration: String
    let version: String
    let commit: String?
    let date: Date
    let runs: Int
    let records: [BenchmarkRecord]
  }

  /// Writes the records to `<layer>-<platform>.json` and prints a Markdown table.
  ///
  /// - Returns: The file the results were written to.
  @discardableResult
  func write(version: String) throws -> URL {
    let url = try save(version: version)
    print(
      """

      GMSnagNav \(version) \(layer) on \(Self.device), \
      \(ProcessInfo.processInfo.operatingSystemVersionString), \(Self.buildConfiguration) build
      | Shape | Size | Expansion | Operation | Median ms | Slowest ms | Host calls | Note |
      |---|---:|---|---|---:|---:|---|---|
      """)
    for record in records { print(Self.row(record)) }
    print("\nResults: \(url.path)")
    return url
  }

  /// Writes the records so far to `<layer>-<platform>.json`, so a run that ends early keeps
  /// what it measured.
  ///
  /// - Returns: The file the results were written to.
  @discardableResult
  func save(version: String) throws -> URL {
    let report = Report(
      layer: layer, platform: Self.platform, device: Self.device,
      operatingSystem: ProcessInfo.processInfo.operatingSystemVersionString,
      configuration: Self.buildConfiguration, version: version, commit: configuration.commit,
      date: Date(), runs: Self.runs, records: records)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    try FileManager.default.createDirectory(
      at: configuration.outputDirectory, withIntermediateDirectories: true)
    let url = configuration.outputDirectory.appending(
      path: "gmsnagnav-benchmark-\(layer)-\(Self.platform).json")
    try encoder.encode(report).write(to: url)
    return url
  }

  private static func row(_ record: BenchmarkRecord) -> String {
    func format(_ value: Double?) -> String {
      guard let value else { return record.timedOut ? "timeout" : "–" }
      return String(format: value < 10 ? "%.3f" : "%.1f", value)
    }
    let calls = record.hostCalls.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }
      .joined(separator: ", ")
    return
      "| \(record.shape.rawValue) | \(record.size) | \(record.expansion) | \(record.operation) "
      + "| \(format(record.medianMilliseconds)) | \(format(record.slowestMilliseconds)) "
      + "| \(calls) | \(record.note ?? "") |"
  }

  static var platform: String {
    #if os(macOS)
      "macOS"
    #elseif targetEnvironment(simulator)
      "iOS-simulator"
    #else
      "iOS"
    #endif
  }

  static var buildConfiguration: String {
    #if DEBUG
      "debug"
    #else
      "release"
    #endif
  }

  /// The hardware model, such as `Mac14,2`; the simulated model in the simulator.
  static var device: String {
    if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {
      return "\(simulated) (simulator)"
    }
    var size = 0
    #if os(macOS)
      let key = "hw.model"
    #else
      let key = "hw.machine"
    #endif
    sysctlbyname(key, nil, &size, nil, 0)
    var buffer = [CChar](repeating: 0, count: size)
    sysctlbyname(key, &buffer, &size, nil, 0)
    return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
  }
}

extension Duration {
  fileprivate var milliseconds: Double {
    Double(components.seconds) * 1_000 + Double(components.attoseconds) / 1e15
  }
}

/// Keeps the optimizer from removing a measured result.
@inline(never)
func blackHole<T>(_ value: T) {
  withExtendedLifetime(value) {}
}
