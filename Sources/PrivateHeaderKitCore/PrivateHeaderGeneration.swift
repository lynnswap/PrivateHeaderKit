import Foundation
import PrivateHeaderKitHelperProtocol
import PrivateHeaderKitSourceInspection

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#endif

package enum PrivateHeaderGeneration {}

extension PrivateHeaderGeneration {
  package struct Source: Hashable, Sendable {
    package let platform: Platform
    package let version: String
    package let build: String?
    package let releaseChannel: ReleaseChannel
    package let imageVariant: ImageVariant

    package enum ImageVariant: Hashable, Sendable {
      case local
      case iPhoneOS(architecture: String, cacheUUID: UUID)
      case iPhoneOSApplication(ApplicationIdentity)
    }

    private struct NormalizedIdentity {
      let version: String
      let build: String?
    }

    package init(
      platform: Platform,
      version: String,
      build: String? = nil,
      metadataIsSeed: Bool,
      imageVariant: ImageVariant = .local
    ) throws {
      let identity = try Self.normalizedIdentity(
        platform: platform,
        version: version,
        build: build
      )
      let releaseChannel: ReleaseChannel = metadataIsSeed ? .beta : .release
      guard releaseChannel != .beta || identity.build != nil else {
        throw ValidationError.seedBuildMissing
      }
      self.platform = platform
      self.version = identity.version
      self.build = identity.build
      self.releaseChannel = releaseChannel
      self.imageVariant = imageVariant
      if case .iPhoneOS(let architecture, _) = imageVariant, architecture.isEmpty {
        throw ValidationError.emptyComponent(field: "architecture")
      }
      if imageVariant != .local, storageIdentifier.utf8.count > Int(NAME_MAX) {
        throw ValidationError.storageIdentifierTooLong(
          actualUTF8Count: storageIdentifier.utf8.count, maximumUTF8Count: Int(NAME_MAX)
        )
      }
      guard self.artifactDirectoryName.utf8.count <= Int(NAME_MAX) else {
        throw ValidationError.artifactDirectoryNameTooLong(
          actualUTF8Count: self.artifactDirectoryName.utf8.count, maximumUTF8Count: Int(NAME_MAX)
        )
      }
    }

    package static func validateIdentity(
      platform: Platform,
      version: String,
      build: String?
    ) throws {
      _ = try normalizedIdentity(
        platform: platform,
        version: version,
        build: build
      )
    }

    package var versionAndBuildDisplayName: String {
      var name = version
      if releaseChannel == .beta {
        name += " beta"
      }
      if let build {
        name += " (\(build))"
      }
      return name
    }

    package var displayName: String {
      "\(platform.rawValue) \(versionAndBuildDisplayName)"
    }

    package var storageIdentifier: String {
      let base = Self.makeStorageIdentifier(platform: platform, version: version, build: build)
      switch imageVariant {
      case .local: return base
      case .iPhoneOS(let architecture, let cacheUUID):
        return base + "-iphoneos-" + Self.encodeStorageField(architecture)
          + "-" + cacheUUID.uuidString.lowercased()
      case .iPhoneOSApplication(let identity):
        return base + "-iphoneos-app-" + identity.storageIdentifier
      }
    }

    package var artifactPlatformDirectoryName: String {
      if imageVariant != .local { return "iPhoneOS" }
      return platform.rawValue
    }

    package var artifactDirectoryName: String {
      let base = Self.makeArtifactDirectoryName(
        version: version,
        build: build,
        releaseChannel: releaseChannel
      )
      switch imageVariant {
      case .local: return base
      case .iPhoneOS(let architecture, let cacheUUID):
        return base + "_" + Self.encodeArtifactField(architecture)
          + "_" + cacheUUID.uuidString.lowercased()
      case .iPhoneOSApplication(let identity):
        return base + "_app_" + identity.storageIdentifier
      }
    }

    private static func normalizedIdentity(
      platform: Platform,
      version: String,
      build: String?
    ) throws -> NormalizedIdentity {
      let version = version.precomposedStringWithCanonicalMapping
      guard !version.isEmpty else {
        throw ValidationError.emptyComponent(field: "version")
      }
      let build =
        build
        .map(\.precomposedStringWithCanonicalMapping)
        .flatMap { $0.isEmpty ? nil : $0 }
      let storageIdentifier = makeStorageIdentifier(
        platform: platform,
        version: version,
        build: build
      )
      guard storageIdentifier.utf8.count <= Int(NAME_MAX) else {
        throw ValidationError.storageIdentifierTooLong(
          actualUTF8Count: storageIdentifier.utf8.count,
          maximumUTF8Count: Int(NAME_MAX)
        )
      }
      return NormalizedIdentity(version: version, build: build)
    }

    private static func makeStorageIdentifier(
      platform: Platform,
      version: String,
      build: String?
    ) -> String {
      let platformName: String
      switch platform {
      case .iOS:
        platformName = "ios"
      case .macOS:
        platformName = "macos"
      case .watchOS:
        platformName = "watchos"
      }

      let version = encodeStorageField(version)
      guard let build else {
        return "\(platformName)-v1-\(version)-b0"
      }
      return "\(platformName)-v1-\(version)-b1-\(encodeStorageField(build))"
    }

    private static func makeArtifactDirectoryName(
      version: String,
      build: String?,
      releaseChannel: ReleaseChannel
    ) -> String {
      var components = [
        isHumanReadableVersion(version) ? version : encodeArtifactField(version)
      ]
      if releaseChannel == .beta {
        components.append("beta")
      }
      if let build {
        components.append(
          isHumanReadableBuild(build) ? build : encodeArtifactField(build)
        )
      }
      return components.joined(separator: "_")
    }

    private static func isHumanReadableVersion(_ value: String) -> Bool {
      guard value != ".", value != ".." else { return false }
      return value.utf8.allSatisfy { byte in
        byte == 0x2e || (0x30...0x39).contains(byte)
      }
    }

    private static func isHumanReadableBuild(_ value: String) -> Bool {
      let bytes = Array(value.utf8)
      var index = bytes.startIndex
      while index < bytes.endIndex, (0x30...0x39).contains(bytes[index]) {
        index += 1
      }
      guard index > bytes.startIndex,
        index < bytes.endIndex,
        (0x41...0x5a).contains(bytes[index])
      else {
        return false
      }
      index += 1
      let digitStart = index
      while index < bytes.endIndex, (0x30...0x39).contains(bytes[index]) {
        index += 1
      }
      guard index > digitStart else { return false }
      return bytes[index...].allSatisfy { (0x61...0x7a).contains($0) }
    }

    private static func encodeArtifactField(_ value: String) -> String {
      let hexDigits = Array("0123456789abcdef")
      var result = ""
      result.reserveCapacity(value.utf8.count * 3)
      for byte in value.utf8 {
        if (0x30...0x39).contains(byte) {
          result.append(hexDigits[Int(byte) - 0x30])
        } else {
          result.append("~")
          result.append(hexDigits[Int(byte >> 4)])
          result.append(hexDigits[Int(byte & 0x0f)])
        }
      }
      return result
    }

    private static func encodeStorageField(_ value: String) -> String {
      let hexDigits = Array("0123456789abcdef")
      var result = ""
      result.reserveCapacity(value.utf8.count * 3)
      for byte in value.utf8 {
        switch byte {
        case 0x2e:
          result.append(".")
        case 0x30...0x39:
          result.append(hexDigits[Int(byte) - 0x30])
        default:
          result.append("~")
          result.append(hexDigits[Int(byte >> 4)])
          result.append(hexDigits[Int(byte & 0x0f)])
        }
      }
      return result
    }

    package enum ValidationError: Error, Equatable, CustomStringConvertible, Sendable {
      case emptyComponent(field: String)
      case storageIdentifierTooLong(actualUTF8Count: Int, maximumUTF8Count: Int)
      case artifactDirectoryNameTooLong(actualUTF8Count: Int, maximumUTF8Count: Int)
      case seedBuildMissing

      package var description: String {
        switch self {
        case .emptyComponent(let field):
          "\(field) must not be empty"
        case .storageIdentifierTooLong(let actualUTF8Count, let maximumUTF8Count):
          "source storage identifier is \(actualUTF8Count) UTF-8 bytes; "
            + "the maximum is \(maximumUTF8Count)"
        case .artifactDirectoryNameTooLong(let actualUTF8Count, let maximumUTF8Count):
          "source artifact directory name is \(actualUTF8Count) UTF-8 bytes; "
            + "the maximum is \(maximumUTF8Count)"
        case .seedBuildMissing:
          "source build is required for a seed runtime"
        }
      }
    }

    package enum ReleaseChannel: String, Hashable, Sendable {
      case release
      case beta
    }

    package enum Platform: String, Codable, CaseIterable, Hashable, Sendable {
      case iOS = "iOS"
      case watchOS = "watchOS"
      case macOS = "macOS"
    }
  }

  package enum ProgressEvent: Equatable, Sendable {
    case runStarted(runID: RunID, totalTargetCount: Int)
    case targetStarted(index: Int, total: Int, displayName: String)
    case targetFinished(
      index: Int,
      total: Int,
      displayName: String,
      status: RunTargetStatus,
      failureSummary: String?
    )
    case warning(GenerationWarning)
    case runFinished(RunSummary)
  }

  package struct GenerationWarning: Hashable, Sendable {
    package let kind: String
    package let relativePath: String
    package let message: String

    package init(kind: String, relativePath: String, message: String) {
      self.kind = kind
      self.relativePath = relativePath
      self.message = message
    }
  }

  /// Counts of files published by this invocation, excluding reused output and unpublished attempts.
  package struct ArtifactCounts: Hashable, Sendable {
    package let objectiveCHeaders: Int
    package let swiftInterfaces: Int
    package let symbolLists: Int

    package init(artifacts: [ArtifactPath]) {
      let paths = Set(artifacts.map(\.rawValue))
      objectiveCHeaders = paths.count { $0.hasSuffix(".h") }
      swiftInterfaces = paths.count { $0.hasSuffix(".swiftinterface") }
      symbolLists = paths.count { $0.hasSuffix(".symbols.tsv") }
    }
  }

  package struct RunSummary: Hashable, Sendable {
    package let runID: RunID
    package let status: RunStatus
    package let targetCounts: TargetCounts
    package let artifactCounts: ArtifactCounts
    package let artifactDirectory: URL
    package let stateDatabaseURL: URL
    package let warnings: [GenerationWarning]
    package let targetFailures: [TargetFailure]

    package init(
      runID: RunID,
      status: RunStatus,
      targetCounts: TargetCounts,
      artifactCounts: ArtifactCounts,
      artifactDirectory: URL,
      stateDatabaseURL: URL,
      warnings: [GenerationWarning] = [],
      targetFailures: [TargetFailure] = []
    ) {
      self.runID = runID
      self.status = status
      self.targetCounts = targetCounts
      self.artifactCounts = artifactCounts
      self.artifactDirectory = artifactDirectory
      self.stateDatabaseURL = stateDatabaseURL
      self.warnings = warnings
      self.targetFailures = targetFailures
    }
  }

  package struct TargetFailure: Hashable, Sendable {
    package let targetID: String
    package let displayName: String
    package let status: RunTargetStatus
    package let message: String?

    package init(
      targetID: String,
      displayName: String,
      status: RunTargetStatus,
      message: String?
    ) {
      self.targetID = targetID
      self.displayName = displayName
      self.status = status
      self.message = message
    }
  }

  package struct Output: Hashable, Sendable {
    package let baseDirectory: URL

    package init(baseDirectory: URL) {
      self.baseDirectory = baseDirectory
    }

    package var artifactBaseDirectory: URL {
      baseDirectory.appendingPathComponent("generated-headers", isDirectory: true)
    }
    package var stateBaseDirectory: URL {
      baseDirectory.appendingPathComponent(".state", isDirectory: true)
    }

    package func artifactDirectory(for source: Source) -> URL {
      artifactBaseDirectory
        .appendingPathComponent(source.artifactPlatformDirectoryName, isDirectory: true)
        .appendingPathComponent(source.artifactDirectoryName, isDirectory: true)
    }

    package func stateDirectory(for source: Source) -> URL {
      stateBaseDirectory.appendingPathComponent(source.storageIdentifier, isDirectory: true)
    }
  }

  package struct Plan: Sendable {
    enum Input: Sendable {
      case local(useSharedCache: Bool)
      case device(DeviceSourceSnapshot)
      case application(ApplicationSourceSnapshot)
    }

    package let source: Source
    package let output: Output
    package var targetQuery: TargetQuery
    package let executionMode: RawDumping.ExecutionMode
    package let preferRuntimeMetadata: Bool
    package let producerVersion: String
    let input: Input

    package init(
      source: Source,
      output: Output,
      targetQuery: TargetQuery = .allAvailable,
      systemRoot: URL,
      helperURL: URL,
      simulator: RawDumping.Simulator? = nil,
      useSharedCache: Bool,
      preferRuntimeMetadata: Bool = false,
      producerVersion: String = PrivateHeaderKitBuildInfo.version
    ) {
      self.source = source
      self.output = output
      self.targetQuery = targetQuery
      if let simulator {
        executionMode = .simulator(helper: helperURL, systemRoot: systemRoot, simulator: simulator)
      } else {
        executionMode = .host(helper: helperURL, systemRoot: systemRoot)
      }
      self.preferRuntimeMetadata = preferRuntimeMetadata
      self.producerVersion = producerVersion
      input = .local(useSharedCache: useSharedCache)
    }

    package init(
      device: DeviceSourceSnapshot,
      connection: RawDumping.SSHConnection,
      output: Output,
      targetQuery: TargetQuery,
      preferRuntimeMetadata: Bool = false
    ) throws {
      source = try device.source()
      self.output = output
      self.targetQuery = targetQuery
      executionMode = .ssh(connection)
      self.preferRuntimeMetadata = preferRuntimeMetadata
      producerVersion = PrivateHeaderKitBuildInfo.version
      input = .device(device)
    }

    package init(
      application: ApplicationSourceSnapshot,
      systemVersion: PrivateHeaderKitOperatingSystemVersion,
      connection: RawDumping.SSHConnection,
      output: Output
    ) throws {
      source = try Source(
        platform: .iOS, version: systemVersion.version, build: systemVersion.build,
        metadataIsSeed: systemVersion.metadataIsSeed,
        imageVariant: .iPhoneOSApplication(application.identity)
      )
      self.output = output
      targetQuery = .allAvailable
      executionMode = .ssh(connection)
      preferRuntimeMetadata = false
      producerVersion = PrivateHeaderKitBuildInfo.version
      input = .application(application)
    }

    package var useSharedCache: Bool {
      switch input {
      case .local(let useSharedCache): useSharedCache
      case .device: true
      case .application: false
      }
    }

    var application: ApplicationSourceSnapshot? {
      guard case .application(let application) = input else { return nil }
      return application
    }

    package var targetDisplayName: String { application?.identity.bundleIdentifier ?? targetQuery.rawValue }
    package var artifactDirectory: URL { output.artifactDirectory(for: source) }
    package var stateDirectory: URL { output.stateDirectory(for: source) }

    package var databaseURL: URL {
      stateDirectory.appendingPathComponent("generation.sqlite", isDirectory: false)
    }
  }

  package enum GenerationError: Error, Equatable, CustomStringConvertible, Sendable {
    case producerVersionMismatch(expected: String, actual: String)
    case emptySharedCacheInventory(cacheUUID: UUID)
    case deviceCacheChanged(expected: UUID, actual: UUID)
    case noDiscoveredTargets(systemRoot: String)
    case unresolvedTargetQuery(missing: [String], ambiguities: [TargetAmbiguity])
    case incompatibleResume(String)
    case resumeRequired(ResumeSummary)
    case runFailed(RunSummary)
    case runInterrupted(RunSummary)
    case infrastructureFailed(RunSummary, message: String)

    package var description: String {
      switch self {
      case .producerVersionMismatch(let expected, let actual):
        "private header helper version mismatch (expected \(expected), actual \(actual))"
      case .deviceCacheChanged(let expected, let actual):
        "device shared cache changed after source discovery (expected \(expected.uuidString.lowercased()), actual \(actual.uuidString.lowercased()))"
      case .emptySharedCacheInventory(let cacheUUID):
        "loaded shared cache \(cacheUUID.uuidString.lowercased()) contains no images"
      case .noDiscoveredTargets(let systemRoot):
        "no private header targets were discovered under \(systemRoot)"
      case .unresolvedTargetQuery(let missing, let ambiguities):
        "target query could not be resolved:\n"
          + (missing.map { "no target matches \"\($0)\"" } + ambiguities.flatMap(\.diagnostics))
            .joined(separator: "\n")
      case .incompatibleResume(let reason):
        "existing generation state is incompatible: \(reason)"
      case .resumeRequired(let summary):
        "existing generation state is unfinished; explicit resume is required for \(summary.latestRunID.rawValue)"
      case .runFailed(let summary):
        "private header generation run \(summary.runID.rawValue) failed for \(summary.targetFailures.count) targets"
      case .runInterrupted(let summary):
        "private header generation run \(summary.runID.rawValue) was interrupted"
      case .infrastructureFailed(let summary, let message):
        "private header generation run \(summary.runID.rawValue) stopped after an infrastructure failure: \(message)"
      }
    }
  }
}
