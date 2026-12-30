import Foundation

/// A searchable application entry (value type, so ranking is pure and testable).
/// The folded representations of `name` are precomputed here, once, at construction
/// (i.e. at index/scan time), so `AppSearch.rank` never re-folds candidate names on
/// a keystroke — names only change on `AppIndex.reload()` (FAB-P4).
struct AppSearchItem: Equatable, Identifiable {
    let name: String
    let bundleID: String?
    let url: URL

    fileprivate let foldedName: AppSearch.FoldedName

    init(name: String, bundleID: String?, url: URL) {
        self.name = name
        self.bundleID = bundleID
        self.url = url
        self.foldedName = AppSearch.FoldedName(name)
    }

    var id: String { bundleID ?? url.path }
}

/// Pure fuzzy filter/rank for the Jetty Menu's app search. A query matches a name
/// if its characters appear in order (subsequence); a contiguous prefix and
/// word-boundary hits score higher. No state, so it's unit-tested. See PLAN.md §8.2.
enum AppSearch {

    /// Items whose name matches `query`, best first. An empty query returns all
    /// items sorted by name.
    ///
    /// The query is tokenized on whitespace so multi-word queries are word-order-
    /// insensitive: "studio visual" finds "Visual Studio Code" (F-L5). Every token
    /// must match (AND); an item's score is the sum of its per-token scores. A
    /// single-token query behaves exactly as a whole-query match did before. Each
    /// token is folded once per call, not once per candidate (FAB-P4 / L6).
    static func rank(_ query: String, in items: [AppSearchItem]) -> [AppSearchItem] {
        let tokens = query.split(whereSeparator: \.isWhitespace).map { Array(fold(String($0))) }
        guard !tokens.isEmpty else {
            return items.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
        let scored = items.compactMap { item -> (AppSearchItem, Int)? in
            var total = 0
            for token in tokens {
                guard let s = score(token, against: item.foldedName) else { return nil }
                total += s
            }
            return (item, total)
        }
        return scored
            .sorted {
                if $0.1 != $1.1 { return $0.1 > $1.1 }
                return $0.0.name.localizedCaseInsensitiveCompare($1.0.name) == .orderedAscending
            }
            .map { $0.0 }
    }

    /// Folds a string so matching is case-, diacritic-, and width-insensitive:
    /// "cafe" matches "Café", "resume" matches "Résumé", "n" matches "ñ", and a
    /// full-width "Ａ" matches "A" — the default behavior in Spotlight/Alfred/Raycast
    /// (H4). Folding is locale-*neutral* (`locale: nil`): a locale-aware fold under
    /// Turkish/Azerbaijani maps "I" to dotless "ı", so "IINA" could never match the
    /// query "iina" (FAB-B11).
    static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                  locale: nil)
    }

    /// All match paths use folded characters. A boundary in the original
    /// name earns its bonus only once, even when ß expands to two s characters.
    fileprivate struct FoldedName: Equatable {
        let characters: [Character]
        let bonuses: [Int]

        init(_ name: String) {
            characters = Array(AppSearch.fold(name))
            var bonuses = Array(repeating: 0, count: characters.count)
            var offset = 0
            var start = name.startIndex
            for i in name.indices.dropFirst() {
                let previous = name[name.index(before: i)]
                let bonus: Int
                if previous == " " || previous == "-" || previous == "_" {
                    bonus = 18
                } else if previous.isLowercase && name[i].isUppercase {
                    bonus = 12
                } else {
                    continue
                }
                // Count each run once at index time. A prior expansion can
                // move this boundary to the right in the folded name.
                offset += AppSearch.fold(String(name[start..<i])).count
                start = i
                if offset < bonuses.count { bonuses[offset] = bonus }
            }
            self.bonuses = bonuses
        }
    }

    /// A match score (higher = better), or `nil` when `query` isn't a subsequence of
    /// `candidate` (case-, diacritic-, and width-insensitive). Exact/prefix matches and
    /// matches that start on word boundaries (after a space, `-`, `_`, or a case bump)
    /// score higher.
    ///
    /// Convenience for tests and one-off checks: folds both sides on the spot.
    /// `rank` instead scores against the folds precomputed on `AppSearchItem`.
    static func score(_ query: String, _ candidate: String) -> Int? {
        score(Array(fold(query)), against: FoldedName(candidate))
    }

    private static func score(_ query: [Character], against name: FoldedName) -> Int? {
        guard !query.isEmpty else { return 0 }
        let chars = name.characters
        guard query.count <= chars.count else { return nil }
        if chars == query { return 1000 }
        if chars.starts(with: query) { return 800 - (chars.count - query.count) }

        var qi = 0
        var score = 0
        var lastMatch = -2
        for ci in chars.indices where qi < query.count {
            if chars[ci] == query[qi] {
                var bonus = 10
                if ci == lastMatch + 1 { bonus += 15 }  // consecutive run
                bonus += ci == 0 ? 20 : name.bonuses[ci]
                score += bonus
                lastMatch = ci
                qi += 1
            }
        }
        guard qi == query.count else { return nil }
        // Prefer shorter candidates among equal matches.
        return score - chars.count / 4
    }

    /// Wraps a selection index by `delta` over `count` items (for ↑/↓ in the menu).
    static func nextIndex(current: Int, delta: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return ((current + delta) % count + count) % count
    }
}
