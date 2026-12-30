import Foundation

/// Chooses which messages of one Find Messages page a Shortcut has to open. Opening a message in
/// Shortcuts is the slow part, so the Shortcut hands over only the chat names of a page and opens
/// the positions this returns.
public enum ChatSelection {
    /// With this many messages or more, a completely empty name list means a wiring mistake.
    static let emptyListLimit = 10

    public struct Result: Equatable, Sendable {
        /// 1-based positions in the page.
        public var positions: [Int]
        /// True when the names could not be lined up with the messages, so every position is
        /// returned and the chat name is checked again when each message is added.
        public var openedAll: Bool
    }

    public enum Failure: Error, Equatable, LocalizedError {
        case noWantedNames
        case badCount(Int)
        case noNames(count: Int)
        case tooManyNames(names: Int, count: Int)
        case notAdvancing

        public var errorDescription: String? {
            switch self {
            case .noWantedNames:
                return "Type at least one sender name (separate several with |)."
            case .badCount(let c):
                return "The page's message count is \(c). Give it the Count of the found messages."
            case .noNames(let c):
                return "No chat names arrived for a page of \(c) messages. Set Chat names to the Conversation of the found messages."
            case .tooManyNames(let n, let c):
                return "\(n) chat names arrived for a page of \(c) messages. Chat names and the count must come from the same Find Messages result."
            case .notAdvancing:
                return "This page ends at the same date as the one before, so Find Messages is not moving forward. Check that the cursor is set from the last message of each page."
            }
        }
    }

    /// The wanted names, split at "|", trimmed, empty ones left out.
    public static func wanted(_ text: String) -> [String] {
        text.split(separator: "|")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// Case-insensitive "contains" against any of the wanted names.
    public static func matches(_ name: String, _ wanted: [String]) -> Bool {
        wanted.contains { name.range(of: $0, options: .caseInsensitive) != nil }
    }

    /// Shortcuts may hand a list over as one text with a line per item.
    public static func normalize(_ names: [String], count: Int) -> [String] {
        guard names.count == 1, count > 1 else { return names }
        let lines = names[0].replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
        return lines.count > 1 ? lines : names
    }

    public static func select(names raw: [String], wanted: [String], count: Int) throws -> Result {
        guard !wanted.isEmpty else { throw Failure.noWantedNames }
        guard count >= 0 else { throw Failure.badCount(count) }
        if count == 0 { return Result(positions: [], openedAll: false) }
        let names = normalize(raw, count: count)
        if names.count > count { throw Failure.tooManyNames(names: names.count, count: count) }
        if names.count < count {
            // Shortcuts may drop empty names, which would shift every later position.
            if names.isEmpty && count >= emptyListLimit { throw Failure.noNames(count: count) }
            return Result(positions: Array(1...count), openedAll: true)
        }
        let positions = names.enumerated().compactMap { matches($1, wanted) ? $0 + 1 : nil }
        return Result(positions: positions, openedAll: false)
    }
}
