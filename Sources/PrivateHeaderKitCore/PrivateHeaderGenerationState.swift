import Foundation

extension PrivateHeaderGeneration {
  package enum RunStatus: String, Codable, CaseIterable, Hashable, Sendable {
    case running
    case completed
    case partial
    case failed
    case interrupted
  }

  package enum RunTargetStatus: String, Codable, CaseIterable, Hashable, Sendable {
    case pending
    case running
    case skipped
    case completed
    case partial
    case failed
    case interrupted
  }

  package struct RunID: RawRepresentable, Codable, CustomStringConvertible, Hashable, Sendable {
    package let rawValue: String

    package init(rawValue: String) {
      precondition(Self.isSafeComponent(rawValue), "invalid run ID")
      self.rawValue = rawValue
    }

    package init(_ rawValue: String) throws {
      guard Self.isSafeComponent(rawValue) else {
        throw StateError.invalidIdentifier(kind: "run", value: rawValue)
      }
      self.rawValue = rawValue
    }

    package var description: String { rawValue }

    package static func isSafeComponent(_ value: String) -> Bool {
      !value.isEmpty
        && value != "."
        && value != ".."
        && !value.contains("/")
        && !value.contains("\0")
    }
  }

  package struct ArtifactPath: RawRepresentable, Codable, CustomStringConvertible, Hashable,
    Sendable
  {
    package let rawValue: String

    package init(rawValue: String) {
      precondition(Self.isSafeRelativePath(rawValue), "invalid artifact path")
      self.rawValue = rawValue
    }

    package init(_ rawValue: String) throws {
      guard Self.isSafeRelativePath(rawValue) else {
        throw StateError.invalidArtifactPath(rawValue)
      }
      self.rawValue = rawValue
    }

    package var description: String { rawValue }

    package static func isSafeRelativePath(_ value: String) -> Bool {
      guard !value.isEmpty, !value.hasPrefix("/"), !value.contains("\0") else {
        return false
      }
      return
        value
        .split(separator: "/", omittingEmptySubsequences: false)
        .allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }
  }

  package struct RunPlan: Hashable, Sendable {
    package let sourceIdentity: String
    package let fingerprint: String
    package let targetIDs: [String]
    package let isResumable: Bool

    package init(
      sourceIdentity: String,
      fingerprint: String,
      targetIDs: [String],
      isResumable: Bool = false
    ) {
      self.sourceIdentity = sourceIdentity
      self.fingerprint = fingerprint
      self.targetIDs = targetIDs
      self.isResumable = isResumable
    }
  }

  package struct TargetAttemptResult: Equatable, Sendable {
    package let targetID: String
    package let displayName: String
    package let kind: String
    package let status: RunTargetStatus
    package let artifacts: [ArtifactPath]
    package let failureSummary: String?
    package let completedAt: Date

    package init(
      targetID: String,
      displayName: String,
      kind: String,
      status: RunTargetStatus,
      artifacts: [ArtifactPath] = [],
      failureSummary: String? = nil,
      completedAt: Date
    ) {
      precondition(
        status == .completed
          || status == .partial
          || status == .failed
          || status == .interrupted,
        "target attempts must end in a terminal attempted state"
      )
      self.targetID = targetID
      self.displayName = displayName
      self.kind = kind
      self.status = status
      self.artifacts = artifacts
      self.failureSummary = failureSummary
      self.completedAt = completedAt
    }
  }

  package struct TargetAttemptSnapshot: Equatable, Sendable {
    package let targetID: String
    package let displayName: String
    package let kind: String
    package let status: RunTargetStatus
    package let artifacts: [ArtifactPath]
    package let failureSummary: String?
  }

  package struct TargetCounts: Equatable, Hashable, Sendable {
    package var total: Int { completed + skipped + unfinished }
    package private(set) var pending = 0
    package private(set) var running = 0
    package private(set) var skipped = 0
    package private(set) var completed = 0
    package private(set) var partial = 0
    package private(set) var failed = 0
    package private(set) var interrupted = 0

    package init(statuses: some Sequence<RunTargetStatus>) {
      for status in statuses {
        switch status {
        case .pending: pending += 1
        case .running: running += 1
        case .skipped: skipped += 1
        case .completed: completed += 1
        case .partial: partial += 1
        case .failed: failed += 1
        case .interrupted: interrupted += 1
        }
      }
    }

    package var unfinished: Int {
      pending + running + partial + failed + interrupted
    }
  }

  package struct RunSnapshot: Equatable, Sendable {
    package let id: RunID
    package let sourceIdentity: String
    package let planFingerprint: String
    package let targetIDs: [String]
    package let startedAt: Date
    package let endedAt: Date?
    package let status: RunStatus
    package let targets: [TargetAttemptSnapshot]

    package var counts: TargetCounts { TargetCounts(statuses: targets.lazy.map(\.status)) }

    package var publishedArtifactCounts: ArtifactCounts {
      // Only completed attempts replace the published files; partial attempts do not.
      ArtifactCounts(artifacts: targets.filter { $0.status == .completed }.flatMap(\.artifacts))
    }
  }

  package struct ResumeTargetDecision: Equatable, Sendable {
    package let targetID: String
    package let status: RunTargetStatus

    package var shouldRun: Bool { status != .completed }
  }

  package struct ResumeSummary: Equatable, Sendable {
    package let latestRunID: RunID
    package let startedAt: Date
    package let updatedAt: Date
    package let targets: [ResumeTargetDecision]

    package var counts: TargetCounts { TargetCounts(statuses: targets.lazy.map(\.status)) }

    package var isUnfinished: Bool {
      targets.contains(where: \.shouldRun)
    }
  }

  package enum StateError: Error, Equatable, CustomStringConvertible, Sendable {
    case invalidIdentifier(kind: String, value: String)
    case invalidArtifactPath(String)
    case missingRun(RunID)
    case unsupportedMigrations([String])

    package var description: String {
      switch self {
      case .invalidIdentifier(let kind, let value):
        "invalid \(kind) identifier: \(value)"
      case .invalidArtifactPath(let path):
        "artifact path is not safe: \(path)"
      case .missingRun(let runID):
        "generation run does not exist: \(runID.rawValue)"
      case .unsupportedMigrations(let identifiers):
        "generation database contains unsupported migrations: \(identifiers.joined(separator: ", "))"
      }
    }
  }
}
