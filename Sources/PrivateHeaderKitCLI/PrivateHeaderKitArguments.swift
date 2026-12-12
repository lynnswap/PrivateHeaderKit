import ArgumentParser
import Foundation
import PrivateHeaderKitCore
import PrivateHeaderKitHelperProtocol

enum PrivateHeaderKitContinuationMode: String, EnumerableFlag, Equatable, Sendable {
    case resume
    case fresh
}

extension PrivateHeaderGeneration.Source.Platform: ArgumentParser.ExpressibleByArgument {}

struct PrivateHeaderKitGenerationArguments: ParsableArguments {
    @Flag(name: .customLong("tool-version"), help: "Print the PrivateHeaderKit build version and exit. --version selects the source OS version.")
    var showsToolVersion = false

    @Option(help: "Source platform: iOS, watchOS, or macOS.")
    var platform: PrivateHeaderGeneration.Source.Platform?

    @Option(name: .customLong("version"), help: "Source OS version.")
    var sourceVersion: String?

    @Option(help: "Source build identifier; required when a simulator version is ambiguous.")
    var build: String?

    @Option(name: .customLong("system-root"), help: "Runtime system root. Required for macOS.")
    var systemRoot: String?

    @Option(name: .customLong("out"), help: "Base directory for generated headers and state. Use alone to start the wizard.")
    var outputBaseDirectory: String?

    @Option(
        name: .customLong("target"),
        help: "Target query, or 'all'.",
        transform: { try PrivateHeaderGeneration.TargetQuery(commaSeparated: $0) }
    )
    var targetQuery: PrivateHeaderGeneration.TargetQuery?

    @Option(name: .customLong("ssh"), help: "SSH destination for an iPhoneOS source (alias or ssh:// URI).")
    var sshDestination: String?

    @Option(name: .customLong("app"), help: "Bundle identifier of an already-running application on the SSH peer.")
    var applicationBundleIdentifier: String?

    @Option(name: .customLong("pid"), help: "Process identifier of an already-running application on the SSH peer.")
    var applicationProcessIdentifier: Int32?

    @Flag(name: .customLong("include-binary"), help: "Publish the recovered application Mach-O for local analysis alongside headers.")
    var includesAnalysisBinary = false

    @Option(help: "Simulator name or UDID for iOS or watchOS generation.")
    var device: String?

    @Option(name: .customLong("sim-helper"), help: "Explicit simulator helper path.")
    var simulatorHelperPath: String?

    @Flag(name: .customLong("runtime-metadata"), help: "Supplement missing Objective-C classes using runtime metadata. Loads the target image and runs its initializers.")
    var preferRuntimeMetadata = false

    @Flag(exclusivity: .exclusive, help: "Continue or restart all-target generation.")
    var continuationMode: PrivateHeaderKitContinuationMode?

    private var continuation: PrivateHeaderGeneration.Continuation {
        switch continuationMode {
        case .resume: .resume
        case .fresh: .restart
        case nil: .automatic
        }
    }

    var usesInteractiveSelection: Bool {
        platform == nil
            && sourceVersion == nil
            && build == nil
            && systemRoot == nil
            && targetQuery == nil
            && device == nil
            && sshDestination == nil
            && applicationBundleIdentifier == nil
            && applicationProcessIdentifier == nil
            && !includesAnalysisBinary
            && simulatorHelperPath == nil
            && !preferRuntimeMetadata
            && continuationMode == nil
    }

    func command() throws -> ParsedCommand {
        if showsToolVersion {
            throw CleanExit.message(PrivateHeaderKitBuildInfo.version)
        }
        if let outputBaseDirectory, outputBaseDirectory.isEmpty {
            throw ValidationError("Argument '--out <out>' must not be empty")
        }
        if usesInteractiveSelection {
            return .interactiveGenerate(outputBaseDirectory: outputBaseDirectory)
        }
        if let sshDestination {
            guard !sshDestination.isEmpty else {
                throw ValidationError("Argument '--ssh <destination>' must not be empty")
            }
            guard platform == nil, sourceVersion == nil, build == nil, systemRoot == nil,
                  device == nil, simulatorHelperPath == nil else {
                throw ValidationError("--ssh reads the source OS from the peer; omit --platform, --version, --build, --system-root, --device, and --sim-helper")
            }
            guard let outputBaseDirectory else {
                throw ValidationError("Missing expected argument '--out <out>'")
            }
            if applicationBundleIdentifier != nil || applicationProcessIdentifier != nil {
                guard targetQuery == nil else { throw ValidationError("--app and --pid select an application; omit --target") }
                guard applicationBundleIdentifier == nil || applicationProcessIdentifier == nil else {
                    throw ValidationError("Specify either --app or --pid")
                }
                guard !preferRuntimeMetadata else {
                    throw ValidationError("--runtime-metadata cannot be used with --app or --pid; recovered applications are parsed statically")
                }
                let selection: SSHGenerateCommand.ApplicationSelection
                if let identifier = applicationBundleIdentifier {
                    guard !identifier.isEmpty, !identifier.contains("\0") else { throw ValidationError("--app must not be empty or contain NUL") }
                    selection = .bundleIdentifier(identifier)
                } else {
                    guard let identifier = applicationProcessIdentifier, identifier > 0 else { throw ValidationError("--pid must be greater than zero") }
                    selection = .processIdentifier(identifier)
                }
                return .generateSSH(.init(
                    destination: sshDestination, outputBaseDirectory: outputBaseDirectory,
                    selection: .application(selection, includesBinary: includesAnalysisBinary),
                    continuation: continuation
                ))
            }
            guard !includesAnalysisBinary else { throw ValidationError("--include-binary requires --app or --pid") }
            guard let targetQuery else {
                throw ValidationError("Missing expected argument '--target <target>'")
            }
            return .generateSSH(.init(
                destination: sshDestination, outputBaseDirectory: outputBaseDirectory,
                selection: .system(targetQuery, preferRuntimeMetadata: preferRuntimeMetadata),
                continuation: continuation
            ))
        }
        guard applicationBundleIdentifier == nil, applicationProcessIdentifier == nil, !includesAnalysisBinary else {
            throw ValidationError("--app, --pid, and --include-binary require --ssh")
        }
        guard let platform else {
            throw ValidationError("Missing expected argument '--platform <platform>'")
        }
        guard let sourceVersion, !sourceVersion.isEmpty else {
            throw ValidationError("Missing expected argument '--version <version>'")
        }
        if let build, build.isEmpty {
            throw ValidationError("Argument '--build <build>' must not be empty")
        }
        guard let outputBaseDirectory else {
            throw ValidationError("Missing expected argument '--out <out>'")
        }
        guard let targetQuery else {
            throw ValidationError("Missing expected argument '--target <target>'")
        }
        if platform == .macOS, systemRoot?.isEmpty != false {
            throw ValidationError("Missing expected argument '--system-root <system-root>'")
        }
        if let systemRoot, systemRoot.isEmpty {
            throw ValidationError("Argument '--system-root <system-root>' must not be empty")
        }
        if let device, device.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw ValidationError("Argument '--device <device>' must not be empty")
        }
        if let simulatorHelperPath, simulatorHelperPath.isEmpty {
            throw ValidationError("Argument '--sim-helper <sim-helper>' must not be empty")
        }
        try PrivateHeaderGeneration.Source.validateIdentity(
            platform: platform,
            version: sourceVersion,
            build: build
        )

        return .generate(GenerateCommand.Options(
            platform: platform,
            version: sourceVersion,
            build: build,
            systemRoot: systemRoot,
            outputBaseDirectory: outputBaseDirectory,
            targetQuery: targetQuery,
            continuation: continuation,
            device: device,
            simulatorHelperPath: simulatorHelperPath,
            preferRuntimeMetadata: preferRuntimeMetadata
        ))
    }
}

struct PrivateHeaderKitArguments: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "privateheaderkit",
        abstract: "Generate private headers and searchable symbols from an installed Apple runtime.",
        usage: "privateheaderkit [<options>]\n       privateheaderkit <subcommand> [<options>]",
        subcommands: [PrivateHeaderKitGenerateAlias.self, PrivateHeaderKitSearchArguments.self, PrivateHeaderKitDecompileArguments.self]
    )

    @OptionGroup var generation: PrivateHeaderKitGenerationArguments

    mutating func validate() throws {
        _ = try generation.command()
    }
}

struct PrivateHeaderKitGenerateAlias: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "generate",
        abstract: "Generate private headers.",
        shouldDisplay: false
    )

    @OptionGroup var generation: PrivateHeaderKitGenerationArguments

    mutating func validate() throws {
        _ = try generation.command()
    }
}

/// The command an invocation selects, with its options.
enum ParsedCommand: Equatable {
    case interactiveGenerate(outputBaseDirectory: String?)
    case generate(GenerateCommand.Options)
    case generateSSH(SSHGenerateCommand.Options)
    case decompile(DecompileCommand.Options)
    case search(SearchCommand.Options)

    /// Parses the command line, starting with the invoked program name.
    init(arguments: [String]) throws {
        let programName = arguments.first ?? "privateheaderkit"
        let invokedName = URL(fileURLWithPath: programName).lastPathComponent
        if legacyPrivateHeaderKitCommandNames.contains(invokedName) {
            throw PrivateHeaderKitCLIError.legacyCommand(invokedName)
        }
        if let firstArgument = arguments.dropFirst().first,
           legacyPrivateHeaderKitCommandNames.contains(firstArgument) {
            throw PrivateHeaderKitCLIError.legacyCommand(firstArgument)
        }

        var parsed = try PrivateHeaderKitArguments.parseAsRoot(Array(arguments.dropFirst()))
        if let decompile = parsed as? PrivateHeaderKitDecompileArguments {
            self = .decompile(try decompile.options())
        } else if let search = parsed as? PrivateHeaderKitSearchArguments {
            self = .search(search.options)
        } else if let root = parsed as? PrivateHeaderKitArguments {
            self = try root.generation.command()
        } else if let generate = parsed as? PrivateHeaderKitGenerateAlias {
            self = try generate.generation.command()
        } else {
            // ArgumentParser represents both `--help` and its built-in `help` command as
            // an internal command value. Running it produces the library's typed CleanExit.
            try parsed.run()
            preconditionFailure("ArgumentParser returned an unhandled command that did not exit")
        }
    }
}
