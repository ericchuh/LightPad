import Foundation

struct AppSearchKey: Hashable {
    let direct: String
    let latinCompact: String
    let initials: String
}

enum SearchEngine {
    static func normalizedDirect(_ text: String) -> String {
        text
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .lowercased()
    }

    static func searchKey(for text: String) -> AppSearchKey {
        let direct = normalizedDirect(text)
        let transliterated = text
            .applyingTransform(.toLatin, reverse: false)?
            .applyingTransform(.stripDiacritics, reverse: false) ?? direct
        let folded = transliterated
            .folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
            .lowercased()
        let tokens = folded.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let latinCompact = tokens.joined()
        let initials = tokens.compactMap { $0.first.map(String.init) }.joined()
        return AppSearchKey(direct: direct, latinCompact: latinCompact, initials: initials)
    }

    static func search(
        query: String,
        apps: [AppItem],
        usageBoost: (String) -> Double
    ) -> [AppItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return apps }
        let directQuery = normalizedDirect(trimmed)
        let latinQuery = searchKey(for: trimmed).latinCompact

        var scored: [(item: AppItem, score: Double)] = []
        scored.reserveCapacity(apps.count)

        for app in apps {
            var best = 0.0
            for key in app.searchKeys {
                let score = matchScore(key: key, directQuery: directQuery, latinQuery: latinQuery)
                if score > best { best = score }
            }
            guard best > 0 else { continue }
            scored.append((app, best + usageBoost(app.id)))
        }

        scored.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            let comparison = lhs.item.name.localizedStandardCompare(rhs.item.name)
            if comparison != .orderedSame { return comparison == .orderedAscending }
            return lhs.item.id < rhs.item.id
        }
        return scored.map(\.item)
    }

    private static func matchScore(
        key: AppSearchKey,
        directQuery: String,
        latinQuery: String
    ) -> Double {
        var best = 0.0

        if !directQuery.isEmpty {
            if key.direct == directQuery {
                best = 200
            } else if key.direct.hasPrefix(directQuery) {
                best = 150
            } else if directQuery.count >= 3, key.direct.contains(directQuery) {
                best = 115
            }
        }

        guard !latinQuery.isEmpty else { return best }

        if key.latinCompact == latinQuery {
            best = max(best, 190)
        } else if key.latinCompact.hasPrefix(latinQuery) {
            best = max(best, 140)
        } else if latinQuery.count >= 3, key.latinCompact.contains(latinQuery) {
            best = max(best, 95)
        }

        if latinQuery.count > 1, key.initials == latinQuery {
            best = max(best, 175)
        } else if key.initials.hasPrefix(latinQuery) {
            best = max(best, 130)
        } else if latinQuery.count >= 2, key.initials.contains(latinQuery) {
            best = max(best, 75)
        }

        if best == 0,
           latinQuery.count >= 2,
           let firstQueryCharacter = latinQuery.first,
           key.initials.contains(firstQueryCharacter),
           isSubsequence(latinQuery, of: key.latinCompact) {
            best = 50 + Double(latinQuery.count) * 2
        }

        return best
    }

    private static func isSubsequence(_ needle: String, of haystack: String) -> Bool {
        guard !needle.isEmpty else { return false }
        var needleIndex = needle.startIndex
        for character in haystack {
            if character == needle[needleIndex] {
                needleIndex = needle.index(after: needleIndex)
                if needleIndex == needle.endIndex { return true }
            }
        }
        return false
    }
}
