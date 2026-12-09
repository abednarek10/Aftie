import Foundation

/// The same normalisation as the server's `_shared/normalize.ts` (ARCHITECTURE §4.1), so the app and
/// the Edge Function agree on what "the same name" is. Golden cases live in
/// `supabase/functions/_shared/fixtures/normalize.json` and both test suites read them.
///
///     "The Beatles & Friends!" -> "beatles and friends";  "Sigur Rós" -> "sigur ros"
public enum NameNormalizer {
    public static func normalize(_ raw: String?) -> String {
        guard let raw, !raw.isEmpty else { return "" }
        var out = String.UnicodeScalarView()
        var pendingSpace = false
        func emit(_ s: Unicode.Scalar) {
            if pendingSpace, !out.isEmpty { out.append(" ") }
            pendingSpace = false
            out.append(s)
        }
        for scalar in raw.decomposedStringWithCompatibilityMapping.lowercased().unicodeScalars {
            if (0x300...0x36F).contains(scalar.value) { continue }            // diacritics
            if scalar == "'" || scalar == "\u{2019}" || scalar == "`" { continue } // apostrophes join words
            if scalar == "&" || scalar == "+" {
                pendingSpace = true
                for s in "and".unicodeScalars { emit(s) }
                pendingSpace = true
                continue
            }
            if isLetterOrNumber(scalar) {
                emit(scalar)
            } else {
                pendingSpace = true
            }
        }
        let s = String(out)
        if s.hasPrefix("the "), s.count > 4 { return String(s.dropFirst(4)) }
        return s
    }

    public static func tokens(_ raw: String?) -> [String] {
        normalize(raw).split(separator: " ").map(String.init)
    }

    static func isLetterOrNumber(_ s: Unicode.Scalar) -> Bool {
        switch s.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .decimalNumber, .letterNumber, .otherNumber:
            return true
        default:
            return false
        }
    }
}
