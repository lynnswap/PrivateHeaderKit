import Foundation
import PrivateHeaderKitCore
import PrivateHeaderKitTooling

extension PrivateHeaderGeneration.Source.Platform {
    var simulatorPlatform: SimulatorPlatform? {
        switch self {
        case .iOS: .iOS
        case .watchOS: .watchOS
        case .macOS: nil
        }
    }

    init(simulatorPlatform: SimulatorPlatform) {
        switch simulatorPlatform {
        case .iOS: self = .iOS
        case .watchOS: self = .watchOS
        }
    }
}

/// Generates headers from a macOS system root or a Simulator runtime.
struct GenerateCommand: Sendable {
    struct Options: Equatable, Sendable {
        let platform: PrivateHeaderGeneration.Source.Platform
        let version: String
        let build: String?
        let systemRoot: String?
        let outputBaseDirectory: String
        let targetQuery: PrivateHeaderGeneration.TargetQuery
        let continuation: PrivateHeaderGeneration.Continuation
        let device: String?
        let simulatorHelperPath: String?
        var preferRuntimeMetadata = false
    }

    let options: Options
    /// The CLI executable, which the helpers are located from.
    let executableURL: URL
    let processRunner: any CommandRunning
    let console: Console

    var simulatorSession: SimulatorSession {
        SimulatorSession(processRunner: processRunner, console: console)
    }

    func run() async throws -> Int32 {
        let outcome = try await simulatorSession.run(for: options) { simulatorResolution in
            do {
                let plan = try await makePlan(simulatorResolution: simulatorResolution)
                do {
                    let preparedGeneration = try await PreparedGeneration(
                        plan: plan,
                        processRunner: processRunner,
                        recoveryReporter: console.error
                    )
                    return try await preparedGeneration.runReporting(
                        to: console,
                        continuation: options.continuation
                    )
                } catch let error as PrivateHeaderGeneration.GenerationError {
                    let cancellationRequested = Task.isCancelled
                    if cancellationRequested {
                        guard case .runInterrupted = error else {
                            throw CancellationError()
                        }
                    }
                    let runStatus = renderPrivateHeaderKitGenerationError(
                        error,
                        sourceDisplayName: plan.source.displayName,
                        targetQuery: plan.targetDisplayName,
                        screenClearer: nil,
                        outputLogger: console.error
                    )
                    return GenerationOutcome(
                        exitCode: cancellationRequested ? 130 : 2,
                        runStatus: runStatus
                    )
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                console.error("error: \(error)")
                return GenerationOutcome(exitCode: 2, runStatus: nil)
            }
        }
        renderPrivateHeaderKitCommandOutcome(
            outcome,
            outputLogger: console.output,
            errorLogger: console.error
        )
        return outcome.exitCode
    }

    /// Describes the generation that the options ask for. Locates the helper and builds it in a package checkout.
    func makePlan(simulatorResolution: SimulatorResolution?) async throws -> PrivateHeaderGeneration.Plan {
        let effectiveSource = try Self.effectiveSource(
            for: options,
            simulatorResolution: simulatorResolution
        )
        let helperPlan = try await HelperPlan.resolve(
            executableURL: executableURL,
            simulatorHelperPath: options.simulatorHelperPath,
            simulatorPlatform: options.platform.simulatorPlatform,
            processRunner: processRunner
        )
        try await helperPlan.buildIfNeeded(using: processRunner)
        return Self.makePlan(
            for: options,
            effectiveSource: effectiveSource,
            helperURL: helperPlan.helperURL,
            simulatorResolution: simulatorResolution
        )
    }

    static func makePlan(
        for options: Options,
        helperURL: URL,
        simulatorResolution: SimulatorResolution?
    ) throws -> PrivateHeaderGeneration.Plan {
        try makePlan(
            for: options,
            effectiveSource: effectiveSource(for: options, simulatorResolution: simulatorResolution),
            helperURL: helperURL,
            simulatorResolution: simulatorResolution
        )
    }

    private static func makePlan(
        for options: Options,
        effectiveSource: EffectiveSource,
        helperURL: URL,
        simulatorResolution: SimulatorResolution?
    ) -> PrivateHeaderGeneration.Plan {
        let source = effectiveSource.source
        let output = PrivateHeaderGeneration.Output(
            baseDirectory: URL(fileURLWithPath: options.outputBaseDirectory, isDirectory: true)
        )
        let simulator = simulatorResolution.map { resolution in
            PrivateHeaderGeneration.RawDumping.Simulator(
                deviceUDID: resolution.resolvedDevice.device.udid,
                version: resolution.runtime.version,
                build: resolution.runtime.build,
                identifier: resolution.runtime.identifier,
                runtimeRoot: canonicalDirectoryURL(path: resolution.runtime.runtimeRoot).path
            )
        }
        return PrivateHeaderGeneration.Plan(
            source: source,
            output: output,
            targetQuery: options.targetQuery,
            systemRoot: effectiveSource.systemRoot,
            helperURL: helperURL,
            simulator: simulator,
            useSharedCache: effectiveSource.useSharedCache,
            preferRuntimeMetadata: options.preferRuntimeMetadata
        )
    }

    private static func effectiveSource(
        for options: Options,
        simulatorResolution: SimulatorResolution?
    ) throws -> EffectiveSource {
        let systemRoot: URL
        let build: String?
        let metadataIsSeed: Bool
        let useSharedCache: Bool
        if options.platform == .macOS, let root = options.systemRoot {
            systemRoot = canonicalDirectoryURL(path: root)
            build = options.build
            metadataIsSeed = try RuntimeReleaseMetadata.isSeed(in: systemRoot, layout: .macOS)
            useSharedCache = systemRoot.path == "/"
        } else {
            guard let simulatorResolution else {
                throw PrivateHeaderKitCLIError.missingSimulatorResolution
            }
            let runtime = simulatorResolution.runtime
            let runtimeRoot = canonicalDirectoryURL(path: runtime.runtimeRoot)
            systemRoot = options.systemRoot.map(canonicalDirectoryURL) ?? runtimeRoot
            useSharedCache = systemRoot == runtimeRoot
            build = options.build ?? (useSharedCache ? runtime.build : nil)
            metadataIsSeed = useSharedCache
                ? simulatorResolution.metadataIsSeed
                : try RuntimeReleaseMetadata.isSeed(in: systemRoot, layout: .simulator)
        }
        return EffectiveSource(
            source: try PrivateHeaderGeneration.Source(
                platform: options.platform,
                version: options.version,
                build: build,
                metadataIsSeed: metadataIsSeed
            ),
            systemRoot: systemRoot,
            useSharedCache: useSharedCache
        )
    }
}

/// The source identity and system root a generation reads, after the release metadata
/// and the resolved Simulator runtime are applied to the options.
private struct EffectiveSource {
    let source: PrivateHeaderGeneration.Source
    let systemRoot: URL
    let useSharedCache: Bool
}

/// The directory at `path` with symbolic links resolved, so that two spellings of one
/// system root compare equal.
func canonicalDirectoryURL(path: String) -> URL {
    URL(fileURLWithPath: path, isDirectory: true)
        .resolvingSymlinksInPath()
        .standardizedFileURL
}
