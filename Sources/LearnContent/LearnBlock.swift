import Foundation

/// One line of a section text. The catalogue stores plain text with inline Markdown; lists and
/// links need their own layout for the hanging indent and for wrapping.
public struct LearnBlock: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case text(String)
        case bullet(String)
        case step(number: Int, String)
        case link(URL)
    }

    public let kind: Kind
    /// True after an empty line.
    public let startsParagraph: Bool

    public static func blocks(in body: String) -> [LearnBlock] {
        var blocks: [LearnBlock] = []
        var startsParagraph = false
        for line in body.split(separator: "\n", omittingEmptySubsequences: false).map({ $0.trimmingCharacters(in: .whitespaces) }) {
            guard !line.isEmpty else { startsParagraph = true; continue }
            blocks.append(LearnBlock(kind: kind(of: line), startsParagraph: startsParagraph))
            startsParagraph = false
        }
        return blocks
    }

    private static func kind(of line: String) -> Kind {
        if line.hasPrefix("• ") { return .bullet(String(line.dropFirst(2))) }
        if line.hasPrefix("https://"), !line.contains(" "), let url = URL(string: line) { return .link(url) }
        if let dot = line.firstIndex(of: "."), let number = Int(line[..<dot]), line[dot...].hasPrefix(". ") {
            return .step(number: number, String(line[dot...].dropFirst(2)))
        }
        return .text(line)
    }
}
