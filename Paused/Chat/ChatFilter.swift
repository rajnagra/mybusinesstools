import Foundation

/// A simple filter that masks offensive words, e.g. "sh*t" → "s***".
///
/// It catches common spellings, letter-for-number swaps (sh1t) and simple
/// endings (-s, -ing, -er). It won't catch everything; mute and block are
/// there for the rest.
enum ChatFilter {
    private static let words: Set<String> = [
        "fuck", "fuk", "fck", "motherfucker", "shit", "bullshit", "bitch", "bastard", "asshole", "arse",
        "arsehole", "dick", "dickhead", "cock", "cunt", "pussy", "twat", "wanker", "wank", "prick",
        "slut", "whore", "douche", "douchebag", "jackass", "dumbass", "piss", "bollocks", "tits",
        "boob", "boobs", "dildo", "porn", "nude", "nudes", "sex", "sexy", "rape", "rapist",
        "nigger", "nigga", "faggot", "fag", "retard", "retarded", "spastic", "spaz", "chink", "spic",
        "kike", "tranny", "dyke", "paki", "wetback", "gook", "coon",
        "kys", "killyourself",
    ]

    private static let endings = ["", "s", "es", "ed", "er", "ers", "ing", "in", "y"]

    private static let swaps: [Character: Character] = [
        "0": "o", "1": "i", "!": "i", "3": "e", "4": "a", "@": "a", "$": "s", "5": "s", "7": "t", "+": "t",
    ]

    /// `text` with offensive words masked.
    static func clean(_ text: String) -> String {
        var result = ""
        var word = ""
        func flush() {
            result += isOffensive(word) ? mask(word) : word
            word = ""
        }
        for ch in text {
            if ch.isLetter || ch.isNumber || swaps[ch] != nil || ch == "*" {
                word.append(ch)
            } else {
                flush()
                result.append(ch)
            }
        }
        flush()
        return result
    }

    static func isOffensive(_ word: String) -> Bool {
        guard word.count >= 2 else { return false }
        let normal = String(word.lowercased().map { swaps[$0] ?? $0 })
        // Collapse stretched letters: "fuuuuck" → "fuck".
        var squeezed = ""
        for ch in normal where squeezed.last != ch { squeezed.append(ch) }
        for candidate in [normal, squeezed] {
            for ending in endings where candidate.hasSuffix(ending) {
                let stem = String(candidate.dropLast(ending.count))
                if words.contains(stem) { return true }
            }
        }
        return false
    }

    private static func mask(_ word: String) -> String {
        guard let first = word.first else { return word }
        return String(first) + String(repeating: "*", count: max(word.count - 1, 2))
    }
}
