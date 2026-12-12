import Foundation
import Testing

@testable import PrivateHeaderKitCore

@Suite
struct PrivateHeaderGenerationRawDumpingTests {
  @Test func hostInvocationUsesOnlyTheSelectedHelperAndStableFlags() throws {
    let cacheUUID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
    let invocation = PrivateHeaderGeneration.RawDumping.makeInvocation(
      executionMode: host,
      inputPath: "/System/Library/PrivateFrameworks/Foo.framework",
      stagingOutputDirectory: stageDirectory,
      preferRuntimeMetadata: true,
      expectedCacheUUID: cacheUUID
    )

    #expect(
      invocation.diagnosticsReportURL.deletingLastPathComponent()
        == stageDirectory.deletingLastPathComponent()
    )
    #expect(
      invocation.processHandshakeReportURL.deletingLastPathComponent()
        == stageDirectory.deletingLastPathComponent()
    )
    #expect(
      invocation.processHandshakeReportURL.lastPathComponent
        == ".privateheaderkit-raw-process-handshake-"
          + invocation.processHandshakeID.uuidString.lowercased()
          + ".json"
    )
    #expect(invocation.processHandshakeReportURL != invocation.diagnosticsReportURL)
    #expect(
      invocation.command == [
        "/opt/privateheaderkit/bin/privateheaderkit", "__raw-dump", "-o", stageDirectory.path,
        "-b", "-h", "-c", "--expected-cache-uuid",
        cacheUUID.uuidString.lowercased(), "-R", "--process-handshake-id",
        invocation.processHandshakeID.uuidString.lowercased(), "--process-handshake-report",
        invocation.processHandshakeReportURL.path, "--diagnostics-report",
        invocation.diagnosticsReportURL.path,
        "/System/Library/PrivateFrameworks/Foo.framework",
      ])
    #expect(invocation.executionMode.environment == ["PH_RUNTIME_ROOT": "/"])
  }

  @Test func simulatorInvocationUsesSimctlAndOverridesRuntimeEnvironment() throws {
    let runtimeRoot = "/Library/Developer/CoreSimulator/RuntimeRoot"
    let invocation = PrivateHeaderGeneration.RawDumping.makeInvocation(
      executionMode: simulatorExecutionMode(runtimeRoot: runtimeRoot),
      inputPath: "/System/Library/Frameworks/UIKit.framework",
      stagingOutputDirectory: stageDirectory,
      preferRuntimeMetadata: true
    )

    #expect(
      invocation.command == [
        "xcrun", "simctl", "spawn", "SIM-001", "/opt/privateheaderkit/bin/privateheaderkit-sim",
        "__raw-dump", "-o", stageDirectory.path, "-b", "-h", "-R",
        "--process-handshake-id", invocation.processHandshakeID.uuidString.lowercased(),
        "--process-handshake-report", invocation.processHandshakeReportURL.path,
        "--diagnostics-report", invocation.diagnosticsReportURL.path,
        "/System/Library/Frameworks/UIKit.framework",
      ])
    #expect(
      invocation.executionMode.environment == [
        "SIMCTL_CHILD_DYLD_ROOT_PATH": runtimeRoot,
        "PH_RUNTIME_ROOT": runtimeRoot,
        "SIMCTL_CHILD_PH_RUNTIME_ROOT": runtimeRoot,
      ])
  }

  @Test(arguments: [false, true])
  func runtimeMetadataSelectionAppliesToEveryExecutionMode(_ prefersRuntimeMetadata: Bool) throws {
    for executionMode in [
      host,
      simulatorExecutionMode(runtimeRoot: "/RuntimeRoot"),
    ] {
      let invocation = PrivateHeaderGeneration.RawDumping.makeInvocation(
        executionMode: executionMode,
        inputPath: "/System/Library/Frameworks/Foundation.framework",
        stagingOutputDirectory: stageDirectory,
        preferRuntimeMetadata: prefersRuntimeMetadata
      )
      #expect(invocation.command.contains("-R") == prefersRuntimeMetadata)
    }
  }

  @Test func sharedCacheInventoryInvocationUsesSelectedHostHelper() {
    let invocation = PrivateHeaderGeneration.RawDumping.makeSharedCacheInventoryInvocation(
      executionMode: host
    )

    #expect(invocation.command == ["/opt/privateheaderkit/bin/privateheaderkit", "__shared-cache-inventory"])
    #expect(invocation.executionMode.environment == ["PH_RUNTIME_ROOT": "/"])
  }

  @Test func sharedCacheInventoryInvocationUsesSimulatorRuntimeCohort() {
    let runtimeRoot = "/Library/Developer/CoreSimulator/RuntimeRoot"
    let invocation = PrivateHeaderGeneration.RawDumping.makeSharedCacheInventoryInvocation(
      executionMode: simulatorExecutionMode(runtimeRoot: runtimeRoot)
    )

    #expect(
      invocation.command == [
        "xcrun", "simctl", "spawn", "SIM-001", "/opt/privateheaderkit/bin/privateheaderkit-sim",
        "__shared-cache-inventory",
      ])
    #expect(
      invocation.executionMode.environment == [
        "SIMCTL_CHILD_DYLD_ROOT_PATH": runtimeRoot,
        "PH_RUNTIME_ROOT": runtimeRoot,
        "SIMCTL_CHILD_PH_RUNTIME_ROOT": runtimeRoot,
      ])
  }

  @Test func sshOnlyRelocatesOutputArguments() throws {
    let invocation = PrivateHeaderGeneration.RawDumping.makeInvocation(
      executionMode: .ssh(.init(destination: "device", directory: "/remote")),
      inputPath: stageDirectory.path,
      stagingOutputDirectory: stageDirectory
    )
    let script = try #require(invocation.command.last)
    #expect(script.contains(stageDirectory.path))
    #expect(script.contains(try #require(invocation.remoteAttemptDirectory) + "/staging"))
  }

  @Test func killedResultNeverSucceedsEvenWithZeroExitStatus() {
    #expect(
      !PrivateHeaderGeneration.RawDumping.Result(terminationStatus: 0, wasKilled: true).succeeded)
    #expect(PrivateHeaderGeneration.RawDumping.Result(terminationStatus: 0).succeeded)
  }

  private let host = PrivateHeaderGeneration.RawDumping.ExecutionMode.host(
    helper: URL(fileURLWithPath: "/opt/privateheaderkit/bin/privateheaderkit"),
    systemRoot: URL(fileURLWithPath: "/")
  )
  private let stageDirectory = URL(
    fileURLWithPath: "/tmp/PrivateHeaderKit/staging", isDirectory: true)
}

private func simulatorExecutionMode(
  runtimeRoot: String
) -> PrivateHeaderGeneration.RawDumping.ExecutionMode {
  .simulator(
    helper: URL(fileURLWithPath: "/opt/privateheaderkit/bin/privateheaderkit-sim"),
    systemRoot: URL(fileURLWithPath: runtimeRoot),
    simulator: .init(
      deviceUDID: "SIM-001", version: "27.0", build: "24A5355q",
      identifier: "com.apple.CoreSimulator.SimRuntime.iOS-27-0",
      runtimeRoot: runtimeRoot
    )
  )
}
