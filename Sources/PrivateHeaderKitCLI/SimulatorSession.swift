import Foundation
import PrivateHeaderKitCore
import PrivateHeaderKitTooling

/// The Simulator runtime and device a generation runs in.
struct SimulatorResolution: Equatable, Sendable {
    let runtime: RuntimeInfo
    let metadataIsSeed: Bool
    let resolvedDevice: ResolvedSimulatorDevice
}

/// Resolves the Simulator a generation runs in and deletes the device again when the CLI
/// created it for this run.
struct SimulatorSession: Sendable {
    let processRunner: any CommandRunning
    let console: Console

    /// Runs `operation` with the Simulator that `options` selects, or with `nil` for macOS.
    func run<Result>(
        for options: GenerateCommand.Options,
        operation: (SimulatorResolution?) async throws -> Result
    ) async throws -> Result {
        let resolution: SimulatorResolution?
        if options.platform.simulatorPlatform == nil {
            resolution = nil
        } else {
            renderPrivateHeaderKitSimulatorPreparation(options, outputLogger: console.output)
            let resolved = try await Self.resolve(for: options, processRunner: processRunner)
            renderPrivateHeaderKitSimulatorReady(
                resolved,
                outputLogger: console.output
            )
            resolution = resolved
        }

        let result: Result
        do {
            result = try await operation(resolution)
        } catch {
            let operationError = error
            if let resolution {
                do {
                    try await finish(resolution)
                } catch {
                    throw CleanupError(
                        device: resolution.resolvedDevice.device,
                        operationError: String(describing: operationError),
                        cleanupError: String(describing: error)
                    )
                }
            }
            throw operationError
        }
        if let resolution {
            do {
                try await finish(resolution)
            } catch {
                throw CleanupError(
                    device: resolution.resolvedDevice.device,
                    operationError: nil,
                    cleanupError: String(describing: error)
                )
            }
        }
        return result
    }

    struct CleanupError: Error, CustomStringConvertible {
        let device: DeviceInfo
        let operationError: String?
        let cleanupError: String

        var description: String {
            let name = "\(device.name) (UDID: \(device.udid))"
            guard let operationError else {
                return "simulator cleanup failed for \(name): \(cleanupError)"
            }
            return "simulator cleanup failed for \(name) after \(operationError): \(cleanupError)"
        }
    }

    private func finish(_ resolution: SimulatorResolution) async throws {
        guard resolution.resolvedDevice.ownership == .runOwned else { return }
        let processRunner = processRunner
        // Detached so that a cancelled run still deletes the device it created.
        try await Task.detached {
            try await Simctl.deleteDevice(
                resolution.resolvedDevice.device,
                runner: processRunner
            )
        }.value
        renderPrivateHeaderKitSimulatorCleanup(outputLogger: console.output)
    }

    /// Finds the runtime `options` names and a booted device in it, creating a device when
    /// `options` names none.
    static func resolve(
        for options: GenerateCommand.Options,
        processRunner: any CommandRunning,
        dedicatedDeviceName: String? = nil
    ) async throws -> SimulatorResolution {
        guard let simulatorPlatform = options.platform.simulatorPlatform else {
            throw PrivateHeaderKitCLIError.missingSimulatorResolution
        }
        let runtime = try await Simctl.findRuntime(
            platform: simulatorPlatform,
            version: options.version,
            build: options.build,
            runner: processRunner
        )
        let metadataIsSeed = try RuntimeReleaseMetadata.isSeed(
            in: canonicalDirectoryURL(path: runtime.runtimeRoot),
            layout: .simulator
        )
        _ = try PrivateHeaderGeneration.Source(
            platform: options.platform,
            version: runtime.version,
            build: runtime.build.isEmpty ? nil : runtime.build,
            metadataIsSeed: metadataIsSeed
        )
        let resolvedDevice = try await Simctl.resolveDevice(
            runtime: runtime,
            query: options.device,
            runner: processRunner,
            dedicatedDeviceName: dedicatedDeviceName
        )
        return SimulatorResolution(
            runtime: runtime,
            metadataIsSeed: metadataIsSeed,
            resolvedDevice: resolvedDevice
        )
    }
}
