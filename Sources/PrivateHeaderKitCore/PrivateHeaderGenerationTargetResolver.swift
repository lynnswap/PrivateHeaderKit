import Foundation
import PrivateHeaderKitSourceInspection

extension PrivateHeaderGeneration {
    package struct TargetQuery: Hashable, Sendable {
        package static let allAvailable = TargetQuery()
        package let rawValue: String
        let terms: [String]
        let requestsAllAvailableTargets: Bool

        private init() {
            rawValue = "all"
            terms = [rawValue]
            requestsAllAvailableTargets = true
        }

        package init(commaSeparated rawValue: String) throws {
            let terms = rawValue
                .split(separator: ",", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            self.rawValue = rawValue
            self.terms = terms
            requestsAllAvailableTargets = try Self.validateAndCheckForAll(terms: terms)
        }

        private static let allAvailableTerms: Set<String> = [
            "all",
            "@all",
            "すべて",
        ]
        private static let systemLibraryPrefix = "/System/Library/"
        private static let usrLibPrefix = "/usr/lib/"

        private static func validateAndCheckForAll(terms: [String]) throws -> Bool {
            guard !terms.isEmpty else {
                throw ValidationError.emptyComponent(field: "query")
            }

            var requestedAll = false
            for term in terms {
                guard !term.isEmpty else {
                    throw ValidationError.emptyComponent(field: "target name")
                }
                if allAvailableTerms.contains(term.lowercased()) {
                    requestedAll = true
                    continue
                }
                guard isSafeTargetSelector(term) else {
                    throw ValidationError.invalidPathComponent(field: "query", value: term)
                }
            }

            if requestedAll && terms.count > 1 {
                throw ValidationError.invalidAllTargetsCombination
            }
            return requestedAll
        }

        private static func isSafeTargetSelector(_ value: String) -> Bool {
            guard !value.contains("\0") else { return false }
            if value.hasPrefix(systemLibraryPrefix) {
                return isValidSystemLibrarySelector(value)
            }
            if value.hasPrefix(usrLibPrefix) {
                return isValidUsrLibDylibSelector(value)
            }
            if value.hasPrefix("/") {
                return false
            }
            let components = value.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            return components.allSatisfy(isSafeRelativePathComponent)
        }

        private static func isValidSystemLibrarySelector(_ value: String) -> Bool {
            let relativePath = String(value.dropFirst(systemLibraryPrefix.count))
            let components = relativePath.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            return components.allSatisfy(isSafeRelativePathComponent)
        }

        private static func isValidUsrLibDylibSelector(_ value: String) -> Bool {
            let name = String(value.dropFirst(usrLibPrefix.count))
            return isSafeRelativePathComponent(name)
                && !name.contains("/")
                && name.lowercased().hasSuffix(".dylib")
        }

        private static func isSafeRelativePathComponent(_ component: String) -> Bool {
            !component.isEmpty
                && component != "."
                && component != ".."
                && !component.contains("..")
        }
    }

    package struct TargetAmbiguity: Hashable, Sendable {
        let query: String
        let candidates: [TargetCandidate]

        var diagnostics: [String] {
            ["target \"\(query)\" matches multiple candidates:"] + candidates.map { candidate in
                "  " + (candidate.aliases.first { $0.hasPrefix("/") } ?? candidate.displayName)
            }
        }
    }

    package enum ValidationError: Error, Equatable, CustomStringConvertible, Sendable {
        case emptyComponent(field: String)
        case invalidPathComponent(field: String, value: String)
        case invalidAllTargetsCombination

        package var description: String {
            switch self {
            case .emptyComponent(let field):
                "\(field) must not be empty"
            case .invalidPathComponent(let field, let value):
                "\(field) is not safe as a path component: \(value)"
            case .invalidAllTargetsCombination:
                "all available targets cannot be combined with explicit target queries"
            }
        }
    }
}

extension TargetDiscovery.Catalog {
    func selectedGroups(
        matching query: PrivateHeaderGeneration.TargetQuery
    ) throws -> [TargetDiscovery.DiscoveredTargetGroup] {
        if query.requestsAllAvailableTargets { return groups }

        var selected: [TargetDiscovery.DiscoveredTargetGroup] = []
        var selectedIDs: Set<String> = []
        var missing: [String] = []
        var ambiguities: [PrivateHeaderGeneration.TargetAmbiguity] = []
        for term in query.terms {
            let matches = matchingGroups(for: term)
            switch matches.count {
            case 0:
                missing.append(term)
            case 1:
                let group = matches[0]
                if selectedIDs.insert(group.selectionCandidate.identifier).inserted {
                    selected.append(group)
                }
            default:
                ambiguities.append(.init(query: term, candidates: matches.map(\.selectionCandidate)))
            }
        }
        guard missing.isEmpty, ambiguities.isEmpty else {
            throw PrivateHeaderGeneration.GenerationError.unresolvedTargetQuery(
                missing: missing, ambiguities: ambiguities
            )
        }
        return selected
    }

    private func matchingGroups(for term: String) -> [TargetDiscovery.DiscoveredTargetGroup] {
        let normalizedTerm = term.lowercased()
        let exact = groups.filter { group in
            group.selectionCandidate.searchableNames.contains {
                $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normalizedTerm
            }
        }
        if !exact.isEmpty { return exact }
        return groups.filter { group in
            group.selectionCandidate.partialSearchableNames.contains {
                $0.lowercased().contains(normalizedTerm)
            }
        }
    }
}
