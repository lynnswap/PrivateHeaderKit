import Foundation
import PrivateHeaderKitTooling

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// The selected helper and the SwiftPM command to build it in a package checkout.
struct HelperPlan: Sendable {
    let helperURL: URL
    private let build: BuildInvocation?

    private struct BuildInvocation: Sendable {
        let command: [String]
        let cwd: URL
    }

    static func resolve(
        executableURL: URL,
        simulatorHelperPath: String?,
        simulatorPlatform: SimulatorPlatform?,
        processRunner: any CommandRunning,
        simulatorArchitecture: String = defaultSimulatorArchitecture()
    ) async throws -> HelperPlan {
        if simulatorPlatform != nil, let url = explicitSimulatorHelperURL(simulatorHelperPath) {
            try requireExecutableSimulatorHelper(url)
            return HelperPlan(helperURL: url, build: nil)
        }
        guard let layout = swiftPMBuildProductLayout(for: executableURL) else {
            let directory = executableURL.resolvingSymlinksInPath().deletingLastPathComponent()
            let name = simulatorPlatform.map(installedSimulatorHelperName) ?? "privateheaderkit-raw-helper"
            let url = directory.appendingPathComponent(name, isDirectory: false)
            if simulatorPlatform != nil { try requireExecutableSimulatorHelper(url) }
            return HelperPlan(helperURL: url, build: nil)
        }

        var command = ["swift", "build", "--force-resolved-versions", "-c", layout.configuration]
        let product: String
        if let simulatorPlatform {
            let triple = simulatorPlatform.swiftPMTriple(architecture: simulatorArchitecture)
            let sdkPath = try lastNonemptyOutputLine(
                await processRunner.runCapture(
                    ["xcrun", "--sdk", simulatorPlatform.sdkName, "--show-sdk-path"],
                    env: nil,
                    cwd: nil
                ),
                failureMessage: "failed to resolve \(simulatorPlatform.userFacingSimulatorName) SDK path"
            )
            command += [
                "--scratch-path", SwiftPMBuildPaths.simulatorScratchURL(repoRoot: layout.repoRoot, triple: triple).path,
                "--sdk", sdkPath, "--triple", triple,
            ]
            product = "privateheaderkit-sim-helper"
        } else {
            product = "privateheaderkit-raw-helper"
        }
        let directory = try swiftPMBinDirectory(
            from: await processRunner.runCapture(command + ["--show-bin-path"], env: nil, cwd: layout.repoRoot),
            destination: simulatorPlatform?.userFacingSimulatorName ?? "host"
        )
        return HelperPlan(
            helperURL: directory.appendingPathComponent(product, isDirectory: false),
            build: BuildInvocation(command: command + ["--product", product], cwd: layout.repoRoot)
        )
    }

    func buildIfNeeded(using processRunner: any CommandRunning) async throws {
        guard let build else { return }
        _ = try await processRunner.runCaptureData(build.command, env: nil, cwd: build.cwd)
    }

    /// The architecture SwiftPM builds the Simulator helper for on this Mac.
    static func defaultSimulatorArchitecture() -> String {
    #if arch(x86_64)
        return currentHostSupportsNativeArm64Simulator() ? "arm64" : "x86_64"
    #else
        return "arm64"
    #endif
    }
}

private func installedSimulatorHelperName(
    for platform: SimulatorPlatform
) -> String {
    switch platform {
    case .iOS:
        "privateheaderkit-sim-helper"
    case .watchOS:
        "privateheaderkit-watch-sim-helper"
    }
}

/// A Simulator helper is started through `simctl spawn`, which reports a helper it cannot
/// start as an ordinary nonzero exit. Checking the file first keeps a missing helper from
/// being recorded as one failure per target.
private func requireExecutableSimulatorHelper(_ url: URL) throws {
    guard Which.find(url.path) != nil else {
        throw ToolingError.message(
            "Simulator helper is missing or not an executable file: \(url.path)"
        )
    }
}

private struct SwiftPMBuildProductLayout {
    let buildRoot: URL
    let configuration: String

    var repoRoot: URL { buildRoot.deletingLastPathComponent() }
}

private func swiftPMBuildProductLayout(for executableURL: URL) -> SwiftPMBuildProductLayout? {
    let directory = executableURL.deletingLastPathComponent()
    let components = directory.pathComponents
    guard let buildIndex = components.lastIndex(of: ".build") else {
        return nil
    }
    let trailing = Array(components.dropFirst(buildIndex + 1))
    let configuration: String?
    switch trailing.count {
    case 1:
        configuration = swiftPMBuildConfiguration(trailing[0])
    case 2:
        configuration = swiftPMBuildConfiguration(trailing[1])
    case 3 where trailing[0] == "out" && trailing[1] == "Products":
        configuration = swiftPMBuildConfiguration(trailing[2])
    default:
        return nil
    }
    guard let configuration else { return nil }
    return SwiftPMBuildProductLayout(
        buildRoot: URL(
            fileURLWithPath: NSString.path(
                withComponents: Array(components.prefix(buildIndex + 1))
            )
        ),
        configuration: configuration
    )
}

private func swiftPMBuildConfiguration(_ value: String) -> String? {
    switch value.lowercased() {
    case "debug": "debug"
    case "release": "release"
    default: nil
    }
}

private func explicitSimulatorHelperURL(_ path: String?) -> URL? {
    path.map {
        URL(fileURLWithPath: PathUtils.expandTilde($0), isDirectory: false)
    }
}

private func swiftPMBinDirectory(from output: String, destination: String) throws -> URL {
    let path = try lastNonemptyOutputLine(
        output,
        failureMessage: "swift build --show-bin-path returned no path for \(destination)"
    )
    guard NSString(string: path).isAbsolutePath else {
        throw ToolingError.message(
            "swift build --show-bin-path returned a relative path for \(destination): \(path)"
        )
    }
    return URL(fileURLWithPath: path, isDirectory: true)
}

private func lastNonemptyOutputLine(_ output: String, failureMessage: String) throws -> String {
    guard let line = output
        .split(whereSeparator: \Character.isNewline)
        .map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) })
        .last(where: { !$0.isEmpty })
    else {
        throw ToolingError.message(failureMessage)
    }
    return line
}

private func currentHostSupportsNativeArm64Simulator() -> Bool {
#if canImport(Darwin)
    var value: Int32 = 0
    var size = MemoryLayout<Int32>.size
    return sysctlbyname("hw.optional.arm64", &value, &size, nil, 0) == 0 && value != 0
#else
    return false
#endif
}
