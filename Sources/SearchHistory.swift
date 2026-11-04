import Foundation

/// The searches made from the app's search field, newest first, kept on the phone so a search can be repeated with a tap.
@MainActor
final class SearchHistory: ObservableObject {
    static let shared = SearchHistory()
    private static let key = "search.history"
    static let limit = 20

    @Published private(set) var terms: [String]

    private init() { terms = UserDefaults.standard.stringArray(forKey: Self.key) ?? [] }

    func add(_ text: String) {
        let term = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return }
        terms.removeAll { $0.caseInsensitiveCompare(term) == .orderedSame }
        terms.insert(term, at: 0)
        if terms.count > Self.limit { terms.removeLast(terms.count - Self.limit) }
        save()
    }

    func remove(_ term: String) {
        terms.removeAll { $0 == term }
        save()
    }

    func clear() {
        terms = []
        save()
    }

    /// The searches that start with, or contain, what is typed (all of them for an empty field); the exact match is left out.
    func matching(_ typed: String) -> [String] {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return terms }
        let found = terms.filter { $0.range(of: text, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        return found.filter { $0.caseInsensitiveCompare(text) != .orderedSame }
    }

    private func save() { UserDefaults.standard.set(terms, forKey: Self.key) }
}
