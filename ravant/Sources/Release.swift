import Foundation

/// Comparer la version publiée sur GitHub à celle qui tourne.
enum Release {
    /// Vrai si `a` est plus récente que `b` : 0.10.0 passe après 0.9.2.
    static func isNewer(_ a: String, than b: String) -> Bool {
        let left = parts(a), right = parts(b)
        guard !left.isEmpty, !right.isEmpty else { return false }
        for i in 0..<max(left.count, right.count) {
            let x = i < left.count ? left[i] : 0, y = i < right.count ? right[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    /// Le numéro de version écrit dans un Info.plist ; rien si le fichier est illisible.
    static func version(inPlist data: Data) -> String? {
        let read = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        guard let text = (read as? [String: Any])?["CFBundleShortVersionString"] as? String,
              !parts(text).isEmpty else { return nil }
        return text
    }

    /// Vide si ce n'est pas une suite de nombres séparés par des points.
    private static func parts(_ text: String) -> [Int] {
        let pieces = text.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = pieces.compactMap { Int($0) }.filter { $0 >= 0 }
        return numbers.count == pieces.count ? numbers : []
    }
}
