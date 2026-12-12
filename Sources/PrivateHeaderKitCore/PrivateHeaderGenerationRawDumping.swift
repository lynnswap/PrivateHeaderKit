import Foundation
import PrivateHeaderKitHelperProtocol

extension PrivateHeaderGeneration {
  package enum RawDumping {
    package static func makeInvocation(
      executionMode: ExecutionMode,
      inputPath: String,
      stagingOutputDirectory: URL,
      preferRuntimeMetadata: Bool = false,
      expectedCacheUUID: UUID? = nil,
      logicalImagePath: String? = nil
    ) -> Invocation {
      let id = UUID()
      let parent = stagingOutputDirectory.deletingLastPathComponent()
      let handshake = parent.appendingPathComponent(
        ".privateheaderkit-raw-process-handshake-\(id.uuidString.lowercased()).json"
      )
      let diagnostics = parent.appendingPathComponent(
        ".privateheaderkit-raw-diagnostics-\(UUID().uuidString.lowercased()).json"
      )
      let attempt = executionMode.remoteAttemptDirectory(for: id)
      func outputPath(_ url: URL) -> String {
        guard let attempt else { return url.path }
        return attempt + "/" + url.lastPathComponent
      }

      var arguments = [
        PrivateHeaderKitHelperCommand.rawDump.rawValue, "-o", outputPath(stagingOutputDirectory),
        "-b", "-h",
      ]
      if let expectedCacheUUID {
        arguments += ["-c", "--expected-cache-uuid", expectedCacheUUID.uuidString.lowercased()]
      }
      if preferRuntimeMetadata { arguments.append("-R") }
      if let logicalImagePath { arguments += ["--image-path", logicalImagePath] }
      arguments += [
        "--process-handshake-id", id.uuidString.lowercased(),
        "--process-handshake-report", outputPath(handshake),
        "--diagnostics-report", outputPath(diagnostics), inputPath,
      ]
      return Invocation(
        executionMode: executionMode,
        inputPath: inputPath,
        stagingOutputDirectory: stagingOutputDirectory,
        processHandshakeID: id,
        processHandshakeReportURL: handshake,
        diagnosticsReportURL: diagnostics,
        command: executionMode.command(arguments, attempt: attempt)
      )
    }

    package static func makeSharedCacheInventoryInvocation(
      executionMode: ExecutionMode
    ) -> SharedCacheInventoryInvocation {
      SharedCacheInventoryInvocation(
        executionMode: executionMode,
        command: executionMode.command([PrivateHeaderKitHelperCommand.sharedCacheInventory.rawValue])
      )
    }
  }
}

extension PrivateHeaderGeneration.RawDumping {
  package enum ExecutionError: Error, Equatable, CustomStringConvertible, Sendable {
    case environmentUnavailable(String)
    case retryPreparationFailed(String)

    package var description: String {
      switch self {
      case .environmentUnavailable(let reason):
        "raw helper execution environment unavailable: \(reason)"
      case .retryPreparationFailed(let reason):
        "could not prepare raw helper retry: \(reason)"
      }
    }
  }

  package enum ContractError: Error, Equatable, CustomStringConvertible, Sendable {
    case missingProcessHandshake(String)
    case invalidProcessHandshake(path: String, reason: String)
    case missingDiagnosticsReport(String)
    case invalidDiagnosticsReport(path: String, reason: String)

    package var description: String {
      switch self {
      case .missingProcessHandshake(let path):
        "raw helper contract failure: successful helper did not write process handshake at \(path)"
      case .invalidProcessHandshake(let path, let reason):
        "raw helper contract failure: invalid process handshake at \(path): \(reason)"
      case .missingDiagnosticsReport(let path):
        "raw helper contract failure: successful helper did not write diagnostics report at \(path)"
      case .invalidDiagnosticsReport(let path, let reason):
        "raw helper contract failure: invalid diagnostics report at \(path): \(reason)"
      }
    }
  }

  package struct Simulator: Hashable, Sendable {
    package let deviceUDID: String
    package let version: String
    package let build: String
    package let identifier: String
    package let runtimeRoot: String

    package init(deviceUDID: String, version: String, build: String, identifier: String, runtimeRoot: String) {
      self.deviceUDID = deviceUDID
      self.version = version
      self.build = build
      self.identifier = identifier
      self.runtimeRoot = runtimeRoot
    }
  }

  package struct SSHConnection: Hashable, Sendable {
    package let destination: String
    package let directory: String
    package let controlPath: String?

    package init(destination: String, directory: String, controlPath: String? = nil) {
      self.destination = destination
      self.directory = directory
      self.controlPath = controlPath
    }
  }

  package enum ExecutionMode: Hashable, Sendable {
    case host(helper: URL, systemRoot: URL)
    case simulator(helper: URL, systemRoot: URL, simulator: Simulator)
    case ssh(SSHConnection)

    package var systemRoot: URL {
      switch self {
      case .host(_, let root), .simulator(_, let root, _): root
      case .ssh: URL(fileURLWithPath: "/", isDirectory: true)
      }
    }

    package var environment: [String: String] {
      switch self {
      case .host(_, let root):
        ["PH_RUNTIME_ROOT": root.path]
      case .simulator(_, let root, _):
        [
          "PH_RUNTIME_ROOT": root.path,
          "SIMCTL_CHILD_PH_RUNTIME_ROOT": root.path,
          "SIMCTL_CHILD_DYLD_ROOT_PATH": root.path,
        ]
      case .ssh: [:]
      }
    }

    fileprivate func command(_ arguments: [String], attempt: String? = nil) -> [String] {
      switch self {
      case .host(let helper, _):
        return [helper.path] + arguments
      case .simulator(let helper, _, let simulator):
        return ["xcrun", "simctl", "spawn", simulator.deviceUDID, helper.path] + arguments
      case .ssh(let connection):
        let helper = connection.directory + "/privateheaderkit-device-helper"
        let command = ([helper] + arguments).map(PrivateHeaderGeneration.RawDumping.shellQuote)
          .joined(separator: " ")
        let script: String
        if let attempt {
          let quote = PrivateHeaderGeneration.RawDumping.shellQuote
          let pidFile = quote(attempt + "/pid")
          script = "mkdir -p " + quote(attempt) + "; "
            + command + " & pid=$!; printf '%s\\n' \"$pid\" > " + pidFile + "; "
            + "trap 'kill \"$pid\" 2>/dev/null; wait \"$pid\"; exit 130' HUP INT TERM; "
            + "wait \"$pid\"; status=$?; rm -f " + pidFile + "; trap - HUP INT TERM; exit \"$status\""
        } else {
          script = command
        }
        return PrivateHeaderGeneration.RawDumping.sshCommand(
          destination: connection.destination, script: script, controlPath: connection.controlPath
        )
      }
    }
  }

  package struct Invocation: Hashable, Sendable {
    package let executionMode: ExecutionMode
    package let inputPath: String
    package let stagingOutputDirectory: URL
    package let processHandshakeID: UUID
    package let processHandshakeReportURL: URL
    package let diagnosticsReportURL: URL
    package let command: [String]
  }

  package struct SharedCacheInventoryInvocation: Hashable, Sendable {
    package let executionMode: ExecutionMode
    package let command: [String]
  }

  package struct Result: Hashable, Sendable {
    package let terminationStatus: Int32
    package let wasKilled: Bool
    package let failureSummary: String?
    package let diagnosticsReport: PrivateHeaderKitRawDumpDiagnosticsReport

    package init(
      terminationStatus: Int32,
      wasKilled: Bool = false,
      failureSummary: String? = nil,
      diagnostics: [PrivateHeaderKitRawDumpDiagnostic] = [],
      omittedDiagnosticCount: UInt = 0
    ) {
      self.terminationStatus = terminationStatus
      self.wasKilled = wasKilled
      self.failureSummary = failureSummary
      self.diagnosticsReport = PrivateHeaderKitRawDumpDiagnosticsReport(
        diagnostics: diagnostics,
        omittedDiagnosticCount: omittedDiagnosticCount
      )
    }

    package init(
      terminationStatus: Int32,
      wasKilled: Bool = false,
      failureSummary: String? = nil,
      diagnosticsReport: PrivateHeaderKitRawDumpDiagnosticsReport
    ) {
      self.terminationStatus = terminationStatus
      self.wasKilled = wasKilled
      self.failureSummary = failureSummary
      self.diagnosticsReport = diagnosticsReport
    }

    package var diagnostics: [PrivateHeaderKitRawDumpDiagnostic] {
      diagnosticsReport.diagnostics
    }

    package var omittedDiagnosticCount: UInt {
      diagnosticsReport.omittedDiagnosticCount
    }

    package var succeeded: Bool {
      terminationStatus == 0 && !wasKilled
    }
  }
}
