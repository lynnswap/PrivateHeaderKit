import PrivateHeaderKitSourceInspection
import Testing

@testable import PrivateHeaderKitCore

@Suite
struct PrivateHeaderGenerationTargetResolverTests {
    @Test func commaSeparatedQueryResolvesTargetsInStableDeduplicatedOrder() throws {
        let uiKit = try group("UIKitCore", kind: .framework)
        let swiftUI = try group("SwiftUI", kind: .framework)
        let catalog = TargetDiscovery.Catalog(groups: [uiKit, swiftUI])
        let query = try PrivateHeaderGeneration.TargetQuery(commaSeparated: "SwiftUI, UIKitCore, SwiftUI")

        #expect(try catalog.selectedGroups(matching: query) == [swiftUI, uiKit])
    }

    @Test func exactMatchWinsOverPartialMatches() throws {
        let exact = try group("UIKit", kind: .framework)
        let catalog = try TargetDiscovery.Catalog(groups: [
            group("UIKitCore", kind: .framework), exact, group("UIKitServices", kind: .privateFramework),
        ])

        #expect(try catalog.selectedGroups(matching: .init(commaSeparated: "UIKit")) == [exact])
    }

    @Test func partialMatchCanResolveSingleCandidate() throws {
        let safari = try group("SafariShared", kind: .privateFramework)
        let catalog = TargetDiscovery.Catalog(groups: [safari])

        #expect(try catalog.selectedGroups(matching: .init(commaSeparated: "safari")) == [safari])
    }

    @Test(arguments: ["UIKit", "NoSuchTarget", "UIKit, NoSuchTarget"])
    func unresolvedQueryReportsEveryProblem(_ input: String) throws {
        let groups = try [
            group("UIKitCore", kind: .framework), group("UIKitServices", kind: .privateFramework),
        ]
        let catalog = TargetDiscovery.Catalog(groups: groups)
        let error = PrivateHeaderGeneration.GenerationError.unresolvedTargetQuery(
            missing: input.contains("NoSuchTarget") ? ["NoSuchTarget"] : [],
            ambiguities: input.contains("UIKit") ? [
                .init(query: "UIKit", candidates: groups.map(\.selectionCandidate))
            ] : []
        )

        #expect(throws: error) {
            try catalog.selectedGroups(matching: .init(commaSeparated: input))
        }
    }

    @Test(arguments: ["all", "すべて", "@all", " ALL "])
    func allAvailableQuerySupportsEnglishAndJapaneseAliases(_ input: String) throws {
        let groups = try [group("UIKit", kind: .framework), group("SwiftUI", kind: .framework)]
        let catalog = TargetDiscovery.Catalog(groups: groups)

        #expect(try catalog.selectedGroups(matching: .init(commaSeparated: input)) == groups)
    }

    @Test func allAvailableCannotBeMixedWithExplicitQueries() throws {
        #expect(throws: PrivateHeaderGeneration.ValidationError.self) {
            _ = try PrivateHeaderGeneration.TargetQuery(commaSeparated: "all, UIKitCore")
        }
    }

    @Test func queryRejectsPathUnsafeTerms() throws {
        #expect(throws: PrivateHeaderGeneration.ValidationError.self) {
            _ = try PrivateHeaderGeneration.TargetQuery(commaSeparated: "../UIKitCore")
        }

        #expect(throws: PrivateHeaderGeneration.ValidationError.self) {
            _ = try PrivateHeaderGeneration.TargetQuery(commaSeparated: "/tmp/libobjc.A.dylib")
        }

        #expect(throws: PrivateHeaderGeneration.ValidationError.self) {
            _ = try PrivateHeaderGeneration.TargetQuery(
                commaSeparated: "/System/Library/PreferenceBundles/../Foo.bundle"
            )
        }

        #expect(throws: PrivateHeaderGeneration.ValidationError.self) {
            _ = try PrivateHeaderGeneration.TargetQuery(commaSeparated: "PreferenceBundles/./Foo.bundle")
        }

        #expect(throws: PrivateHeaderGeneration.ValidationError.self) {
            _ = try PrivateHeaderGeneration.TargetQuery(commaSeparated: "/usr/lib/subdir/libobjc.A.dylib")
        }
    }

    @Test func candidatesKeepKindMetadataOutOfUserFacingSelectionRequirements() throws {
        let dylib = try group("libobjc.A.dylib", kind: .usrLibDylib, aliases: ["objc runtime"])
        let catalog = TargetDiscovery.Catalog(groups: [dylib])

        for term in ["objc runtime", "/usr/lib/libobjc.A.dylib"] {
            #expect(try catalog.selectedGroups(matching: .init(commaSeparated: term)) == [dylib])
        }
    }
}

private func group(
    _ displayName: String,
    kind: TargetKind,
    aliases: [String] = []
) throws -> TargetDiscovery.DiscoveredTargetGroup {
    let candidate = try TargetCandidate(
        identifier: "target.\(displayName)", displayName: displayName, kind: kind, aliases: aliases
    )
    return .init(selectionCandidate: candidate, primaryTarget: nil, childTargets: [])
}
