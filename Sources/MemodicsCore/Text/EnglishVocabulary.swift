import Foundation

/// Decides whether a provider-supplied vocabulary item may become learnable
/// English vocabulary. Any language is still translated; only items written in
/// Latin script are stored, counted, highlighted and reviewed.
///
/// This is a script check, not language detection: French or Spanish items pass
/// (their letters are Latin) while Japanese, Chinese, Korean, Cyrillic and
/// full-width Latin do not.
public enum EnglishVocabulary {

    /// Latin-script letter ranges: Basic Latin, Latin-1 Supplement through
    /// Latin Extended-B, Latin Extended Additional, and Latin ligatures (ﬁ, ﬂ, …).
    private static let latinRanges: [ClosedRange<UInt32>] = [
        0x0041...0x005A, 0x0061...0x007A, 0x00C0...0x024F, 0x1E00...0x1EFF, 0xFB00...0xFB06,
    ]

    /// ≥1 letter, and every letter in the Latin ranges. Modifier letters, marks,
    /// digits, spaces, punctuation and symbols are ignored.
    ///
    /// Schema v4's one-time purge uses this predicate; changing it later does not
    /// re-run v4.
    public static func isLatinScript(_ text: String) -> Bool {
        var sawLetter = false
        for scalar in text.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .otherLetter:
                guard latinRanges.contains(where: { $0.contains(scalar.value) }) else { return false }
                sawLetter = true
            default:
                continue
            }
        }
        return sawLetter
    }

    /// Both the lemma and the surface form must be Latin script.
    public static func accepts(_ item: AnalyzedVocabulary) -> Bool {
        isLatinScript(item.lemma) && isLatinScript(item.surfaceForm)
    }
}
