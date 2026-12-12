import Foundation
import MachOSwiftSection
import SwiftDeclaration
import SwiftDeclarationRendering
import SwiftInterface

func dumpSwift(
    machO: RawMachO,
    imagePath: String,
    outputDir: URL,
    options: DumpOptions,
    fileManager: FileManager
) async throws {
    func buildInterface<MachO: FieldLayoutRenderable>(in image: MachO) async throws -> String {
        var handlers: [SwiftIndexEvents.Handler] = []
        if options.logSwiftEvents {
            let moduleName = URL(fileURLWithPath: imagePath).lastPathComponent
            handlers.append(SwiftInterfaceTimingHandler(label: moduleName))
        }
        let builder = try SwiftInterfaceBuilder(configuration: .init(), eventHandlers: handlers, in: image)
        let prepareStart = profileNowNanoseconds(enabled: options.profile)
        try await builder.prepare()
        profileLogDuration(enabled: options.profile, imagePath: imagePath, name: "dumpSwift.prepare", since: prepareStart)

        let printStart = profileNowNanoseconds(enabled: options.profile)
        let text = try await builder.printRoot().string
        profileLogDuration(enabled: options.profile, imagePath: imagePath, name: "dumpSwift.printRoot", since: printStart)
        return text
    }

    try await dumpSwiftInterface(
        imagePath: imagePath,
        outputDir: outputDir,
        options: options,
        fileManager: fileManager
    ) {
        switch machO {
        case .file(let file): try await buildInterface(in: file)
        case .loaded(let image): try await buildInterface(in: image)
        }
    }
}

func swiftInterfaceOutputURL(imagePath: String, outputDir: URL) -> URL {
    let moduleName = URL(fileURLWithPath: imagePath).lastPathComponent
    return outputDir.appendingPathComponent(safeFileName(baseName: moduleName, extension: ".swiftinterface"))
}

func shouldSkipSwiftInterface(
    imagePath: String,
    outputDir: URL,
    options: DumpOptions,
    fileManager: FileExistenceChecking
) -> Bool {
    options.skipExisting && fileManager.fileExists(atPath: swiftInterfaceOutputURL(imagePath: imagePath, outputDir: outputDir).path)
}

func dumpSwiftInterface(
    imagePath: String,
    outputDir: URL,
    options: DumpOptions,
    fileManager: FileManager,
    buildInterface: () async throws -> String
) async throws {
    let outputURL = swiftInterfaceOutputURL(imagePath: imagePath, outputDir: outputDir)

    if shouldSkipSwiftInterface(imagePath: imagePath, outputDir: outputDir, options: options, fileManager: fileManager) {
        return
    }

    do {
        let text = try await withSilencedStdout(!options.verbose) {
            try await buildInterface()
        }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return
        }
        try fileManager.createDirectory(at: outputDir, withIntermediateDirectories: true)
        let writeStart = profileNowNanoseconds(enabled: options.profile)
        try text.write(to: outputURL, atomically: true, encoding: .utf8)
        profileLogDuration(enabled: options.profile, imagePath: imagePath, name: "dumpSwift.writeFile", since: writeStart)
    } catch {
        if options.verbose {
            fputs("Swift interface generation failed for \(imagePath): \(error)\n", stderr)
        }
        throw error
    }
}
