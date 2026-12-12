import Foundation
import PrivateHeaderKitTooling

public typealias TestCaptureChunksHandler = @Sendable (
    [String],
    [String: String]?,
    URL?,
    CommandStandardOutputConsumer
) async throws -> Void

public typealias TestCaptureHandler = @Sendable (
    [String],
    [String: String]?,
    URL?
) async throws -> String

public typealias TestInputHandler = @Sendable (
    [String],
    Data,
    [String: String]?,
    URL?
) async throws -> Void

public struct RecordedInputCommand: Equatable, Sendable {
    public let command: [String]
    public let input: Data
    public let env: [String: String]?
    public let cwd: URL?

    public init(command: [String], input: Data, env: [String: String]?, cwd: URL?) {
        self.command = command
        self.input = input
        self.env = env
        self.cwd = cwd
    }
}

public struct RecordedCommand: Equatable, Sendable {
    public let command: [String]
    public let env: [String: String]?
    public let cwd: URL?

    public init(command: [String], env: [String: String]?, cwd: URL?) {
        self.command = command
        self.env = env
        self.cwd = cwd
    }
}

public actor RecordingCommandRunner: CommandRunning {
    private var interactiveCommands: [RecordedCommand] = []
    private var inputCommands: [RecordedInputCommand] = []
    private var captureCommands: [RecordedCommand] = []
    private var simpleCommands: [RecordedCommand] = []
    private var streamingCommands: [RecordedCommand] = []

    private var captureOutputs: [String: String] = [:]
    private var captureOutputQueues: [String: [String]] = [:]
    private var captureChunks: [String: [Data]] = [:]
    private var captureHandler: TestCaptureHandler?
    private var inputHandler: TestInputHandler?
    private var interactiveHandler: (@Sendable ([String], [String: String]?, URL?) async throws -> Void)?
    private var captureChunksHandler: TestCaptureChunksHandler?
    private var simpleHandler: (@Sendable ([String], [String: String]?, URL?) async throws -> Void)?
    private var streamingHandler:
        (@Sendable ([String], [String: String]?, URL?) async throws -> StreamingCommandResult)?

    public init() {}

    public func setInteractiveHandler(
        _ handler: (@Sendable ([String], [String: String]?, URL?) async throws -> Void)?
    ) {
        interactiveHandler = handler
    }

    public func interactiveCommandSnapshot() -> [RecordedCommand] {
        interactiveCommands
    }

    public func runInteractive(
        _ command: [String],
        env: [String: String]?,
        cwd: URL?
    ) async throws {
        interactiveCommands.append(RecordedCommand(command: command, env: env, cwd: cwd))
        try await interactiveHandler?(command, env, cwd)
    }

    public func setInputHandler(_ handler: TestInputHandler?) {
        inputHandler = handler
    }

    public func inputCommandSnapshot() -> [RecordedInputCommand] {
        inputCommands
    }

    public func runWithInputFile(
        _ command: [String],
        inputFile: URL,
        env: [String: String]?,
        cwd: URL?
    ) async throws {
        let input = try Data(contentsOf: inputFile)
        inputCommands.append(RecordedInputCommand(command: command, input: input, env: env, cwd: cwd))
        try await inputHandler?(command, input, env, cwd)
    }

    public func setCaptureOutput(_ output: String, for command: [String]) {
        captureOutputs[key(for: command)] = output
    }

    public func setCaptureOutputs(_ outputs: [String], for command: [String]) {
        captureOutputQueues[key(for: command)] = outputs
    }

    public func setCaptureChunks(_ chunks: [Data], for command: [String]) {
        captureChunks[key(for: command)] = chunks
    }

    public func setCaptureChunksHandler(_ handler: TestCaptureChunksHandler?) {
        captureChunksHandler = handler
    }

    public func setCaptureHandler(_ handler: TestCaptureHandler?) {
        captureHandler = handler
    }

    public func setSimpleHandler(
        _ handler: (@Sendable ([String], [String: String]?, URL?) async throws -> Void)?
    ) {
        simpleHandler = handler
    }

    public func setStreamingHandler(
        _ handler:
            (@Sendable ([String], [String: String]?, URL?) async throws -> StreamingCommandResult)?
    ) {
        streamingHandler = handler
    }

    public func captureCommandSnapshot() -> [RecordedCommand] {
        captureCommands
    }

    public func simpleCommandSnapshot() -> [RecordedCommand] {
        simpleCommands
    }

    public func streamingCommandSnapshot() -> [RecordedCommand] {
        streamingCommands
    }

    public func runCaptureData(
        _ command: [String],
        env: [String: String]?,
        cwd: URL?
    ) async throws -> Data {
        if let captureHandler {
            captureCommands.append(RecordedCommand(command: command, env: env, cwd: cwd))
            return Data(try await captureHandler(command, env, cwd).utf8)
        }
        return Data(try captureOutput(command, env: env, cwd: cwd).utf8)
    }

    public func runCaptureChunks(
        _ command: [String],
        env: [String: String]?,
        cwd: URL?,
        consumeStandardOutput: @escaping CommandStandardOutputConsumer
    ) async throws {
        if let captureChunksHandler {
            captureCommands.append(RecordedCommand(command: command, env: env, cwd: cwd))
            try await captureChunksHandler(command, env, cwd, consumeStandardOutput)
            return
        }
        let commandKey = key(for: command)
        let chunks: [Data]
        if let configuredChunks = captureChunks[commandKey] {
            captureCommands.append(RecordedCommand(command: command, env: env, cwd: cwd))
            chunks = configuredChunks
        } else {
            chunks = [Data(try captureOutput(command, env: env, cwd: cwd).utf8)]
        }
        for chunk in chunks {
            try Task.checkCancellation()
            try await consumeStandardOutput(chunk)
        }
        try Task.checkCancellation()
    }

    public func runSimple(
        _ command: [String],
        env: [String: String]?,
        cwd: URL?
    ) async throws {
        simpleCommands.append(RecordedCommand(command: command, env: env, cwd: cwd))
        try await simpleHandler?(command, env, cwd)
    }

    public func runBuffered(
        _ command: [String],
        env: [String: String]?,
        cwd: URL?
    ) async throws -> StreamingCommandResult {
        streamingCommands.append(RecordedCommand(command: command, env: env, cwd: cwd))
        if let streamingHandler {
            return try await streamingHandler(command, env, cwd)
        }
        return StreamingCommandResult(status: 0, wasKilled: false, lastLines: [])
    }

    private func key(for command: [String]) -> String {
        command.joined(separator: "\u{1f}")
    }

    private func captureOutput(
        _ command: [String],
        env: [String: String]?,
        cwd: URL?
    ) throws -> String {
        captureCommands.append(RecordedCommand(command: command, env: env, cwd: cwd))
        let commandKey = key(for: command)
        if var outputs = captureOutputQueues[commandKey], !outputs.isEmpty {
            let output = outputs.removeFirst()
            captureOutputQueues[commandKey] = outputs
            return output
        }
        guard let output = captureOutputs[commandKey] else {
            throw ToolingError.message(
                "unexpected runCapture command: \(command.joined(separator: " "))"
            )
        }
        return output
    }
}

public struct TestDirectories {
    public let root: URL
    public let runtimeRoot: URL
    public let outDir: URL
    public let stageDir: URL

    public init(root: URL) {
        self.root = root
        self.runtimeRoot = root.appendingPathComponent("RuntimeRoot", isDirectory: true)
        self.outDir = root.appendingPathComponent("Out", isDirectory: true)
        self.stageDir = root.appendingPathComponent(".tmp-stage", isDirectory: true)
    }

    public func create() throws {
        try FileManager.default.createDirectory(at: runtimeRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
    }

    public func createFramework(_ name: String, category: String = "Frameworks") throws -> URL {
        let url = runtimeRoot
            .appendingPathComponent("System/Library", isDirectory: true)
            .appendingPathComponent(category, isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    public func createSystemLibraryBundle(_ relativePath: String) throws -> URL {
        let url = appending(relativePath, to: runtimeRoot.appendingPathComponent("System/Library", isDirectory: true))
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    public func createUsrLibDylib(_ name: String) throws -> URL {
        let url = runtimeRoot
            .appendingPathComponent("usr", isDirectory: true)
            .appendingPathComponent("lib", isDirectory: true)
            .appendingPathComponent(name, isDirectory: false)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        _ = FileManager.default.createFile(atPath: url.path, contents: Data())
        return url
    }
}

public func makeTemporaryTestDirectories() throws -> TestDirectories {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("PrivateHeaderKitTests-\(UUID().uuidString)", isDirectory: true)
    let dirs = TestDirectories(root: root)
    try dirs.create()
    return dirs
}

public final class RawDumpFixtureRunner {
    public private(set) var sourcePaths: [String] = []
    public var failingSourceSuffixes: Set<String>

    public init(failingSourceSuffixes: Set<String> = []) {
        self.failingSourceSuffixes = failingSourceSuffixes
    }

    public func handle(command: [String], env _: [String: String]?, cwd _: URL?) throws -> StreamingCommandResult {
        let parsed = try parseRawDumpCommand(command)
        sourcePaths.append(parsed.sourcePath)

        if failingSourceSuffixes.contains(where: { parsed.sourcePath.hasSuffix($0) }) {
            return StreamingCommandResult(
                status: 1,
                wasKilled: false,
                lastLines: ["simulated failure for \(parsed.sourcePath)"]
            )
        }

        let outputDir = outputDirectory(stageDir: parsed.stageDir, sourcePath: parsed.sourcePath)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
        try Data("// generated: \(parsed.sourcePath)\n".utf8)
            .write(to: outputDir.appendingPathComponent("Generated.h", isDirectory: false))
        return StreamingCommandResult(status: 0, wasKilled: false, lastLines: [])
    }

    private func parseRawDumpCommand(_ command: [String]) throws -> (stageDir: URL, sourcePath: String) {
        guard let outIndex = command.firstIndex(of: "-o"), outIndex + 1 < command.count else {
            throw ToolingError.message("raw dump command missing -o: \(command.joined(separator: " "))")
        }
        let stageDir = URL(fileURLWithPath: command[outIndex + 1], isDirectory: true)
        let tail = Array(command.dropFirst(outIndex + 2))
        let sourcePath: String
        if let recursiveIndex = tail.firstIndex(of: "-r"), recursiveIndex + 1 < tail.count {
            sourcePath = tail[recursiveIndex + 1]
        } else if let firstPath = tail.first(where: { !$0.hasPrefix("-") }) {
            sourcePath = firstPath
        } else {
            throw ToolingError.message("raw dump command missing source path: \(command.joined(separator: " "))")
        }
        return (stageDir, sourcePath)
    }

    private func outputDirectory(stageDir: URL, sourcePath: String) -> URL {
        if let range = sourcePath.range(of: "/System/Library/") {
            let relativePath = String(sourcePath[range.upperBound...])
            return appending(relativePath, to: stageDir.appendingPathComponent("System/Library", isDirectory: true))
                .appendingPathComponent("Headers", isDirectory: true)
        }

        if let range = sourcePath.range(of: "/usr/lib/") {
            let relativePath = String(sourcePath[range.upperBound...])
            return stageDir
                .appendingPathComponent("usr", isDirectory: true)
                .appendingPathComponent("lib", isDirectory: true)
                .appendingPathComponent(relativePath, isDirectory: true)
                .appendingPathComponent("Headers", isDirectory: true)
        }

        return stageDir
            .appendingPathComponent(sourcePath.trimmingCharacters(in: CharacterSet(charactersIn: "/")), isDirectory: true)
            .appendingPathComponent("Headers", isDirectory: true)
    }
}

private func appending(_ relativePath: String, to base: URL) -> URL {
    var url = base
    for part in relativePath.split(separator: "/").map(String.init) {
        url.appendPathComponent(part, isDirectory: true)
    }
    return url
}
