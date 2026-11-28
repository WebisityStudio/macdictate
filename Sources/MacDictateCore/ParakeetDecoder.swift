import Foundation

public enum ParakeetDecoder {
    public static let maxTokensPerStep = 10
    public struct Vocabulary { public let tokens: [String]; public let blankIndex: Int }
    public enum VocabularyError: Error { case empty, missingBlank, invalidShape }
    public static func loadVocab(_ lines: [String]) throws -> Vocabulary {
        var map: [Int: String] = [:], blank = -1
        for line in lines {
            guard let sep = line.lastIndex(of: " "), let id = Int(line[line.index(after: sep)...].trimmingCharacters(in: .newlines)), id >= 0, id <= 100_000 else { continue }
            let token = String(line[..<sep]); map[id] = token
            if token == "<blk>" { blank = id }
        }
        guard let maxID = map.keys.max() else { throw VocabularyError.empty }
        guard blank >= 0 else { throw VocabularyError.missingBlank }
        return .init(tokens: (0...maxID).map { map[$0] ?? "" }, blankIndex: blank)
    }
    public static func decodeTokens(_ ids: [Int32], vocabulary: Vocabulary) -> String {
        let pieces = ids.compactMap { id -> String? in
            guard id >= 0, id < vocabulary.tokens.count, id != vocabulary.blankIndex else { return nil }
            let piece = vocabulary.tokens[Int(id)]
            return piece == "<unk>" || piece == "<blk>" ? nil : piece.replacingOccurrences(of: "▁", with: " ")
        }.joined()
        return pieces.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"\s+([.,!?;:])"#, with: "$1", options: .regularExpression)
    }
    public static func chooseThreadCount(configured: Int = 0, processors: Int = ProcessInfo.processInfo.processorCount) -> Int {
        configured > 0 ? configured : min(6, max(2, max(1, processors)/2))
    }
    public static func argMax(_ values: [Float]) -> Int {
        guard !values.isEmpty else { return 0 }
        var best = 0
        for index in values.indices where values[index] > values[best] { best = index }
        return best
    }
}
