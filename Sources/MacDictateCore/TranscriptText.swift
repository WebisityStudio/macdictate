import Foundation

public enum TranscriptText {
    private static let soundWords: Set<String> = Set("blank audio silence silent pause speech foreign music musical song singing sings humming hums whistling whistles applause applauding clapping claps cheering cheers laughter laugh laughs laughing chuckle chuckles chuckling giggle giggles giggling cough coughs coughing sneeze sneezes sneezing sniff sniffs sniffing sniffles sniffling sigh sighs sighing gasp gasps gasping groan groans groaning yawn yawns yawning breath breaths breathing breathes inhales exhales panting throat noise noises sound sounds static beep beeps beeping buzz buzzing ringing rings click clicks clicking typing tapping knocking knock knocks footsteps rustling thud bang crash whoosh chime chimes ding door slams crying cries sobbing sobs screaming screams shouting shouts inaudible unintelligible indistinct mumbling mumbles muttering mutters whispering whispers crosstalk chatter chattering engine traffic wind rain thunder siren chirping barking".split(separator: " ").map(String.init))
    private static let descriptorWords: Set<String> = Set("the a an and in of on with no some soft softly gentle gently light lightly loud loudly quiet quietly faint faintly distant background heavy heavily upbeat dramatic suspenseful ominous cheerful sad slow fast intense mysterious tense eerie calm relaxing nervous nervously playing plays continues continuing fades fading ends starts begins audience crowd people man woman men women person speaker speaking speaks language clears clearing phone keyboard dog birds".split(separator: " ").map(String.init))
    private static func replace(_ text: String, _ pattern: String, _ replacement: String, insensitive: Bool = false) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: insensitive ? [.caseInsensitive] : []) else { return text }
        return regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: replacement)
    }
    private static func transform(_ text: String, _ pattern: String, insensitive: Bool = false, body: (String, [String]) -> String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: insensitive ? [.caseInsensitive] : []) else { return text }
        var result = text
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let range = Range(match.range, in: result), let originalRange = Range(match.range, in: text) else { continue }
            let groups = (1..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
            result.replaceSubrange(range, with: body(String(text[originalRange]), groups))
        }
        return result
    }
    public static func isAnnotation(_ inner: String) -> Bool {
        let punctuation = CharacterSet(charactersIn: ".,!?;:\"'’")
        let words = inner.components(separatedBy: CharacterSet(charactersIn: " \t_-\u{1}")).map { $0.trimmingCharacters(in: punctuation).lowercased() }.filter { !$0.isEmpty }
        return !words.isEmpty && words.count <= 6 && words.contains(where: soundWords.contains) && words.allSatisfy { soundWords.contains($0) || descriptorWords.contains($0) }
    }
    public static func stripAnnotations(_ raw: String) -> String {
        var text = raw
        for pattern in [#"\[([^\[\]\r\n]{1,80})\]"#, #"\(([^()\r\n]{1,80})\)"#, #"\*([^*\r\n]{1,60})\*"#] {
            text = transform(text, pattern) { match, groups in isAnnotation(groups[0]) ? "\u{1}" : match }
        }
        text = replace(text, "[♩♪♫♬]+", "\u{1}")
        text = replace(text, #"\s+"#, " ")
        let run = "\u{1}(?:\\s*\u{1})*"
        text = replace(text, #"(?:^|(?<=[.!?,;:]))\s*"# + run + #"\s*[.,;:!?]+"#, "")
        text = replace(text, #"\s*"# + run + #"\s*(?=[.,;:!?])"#, "")
        text = replace(text, #"\s*"# + run + #"\s*"#, " ")
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    public static func tidy(_ raw: String, customWords: String = "") -> String {
        var text = stripAnnotations(raw)
        text = replace(text, #"^(?:(?:um+|uh+|er+m?|ah+|hmm+)\b[,\s]*)+"#, "", insensitive: true)
        text = transform(text, #"(?:,\s*|\s+)(?:um+|uh+|er+m?|hmm+)\b(?:\s*,|\s+(?=[A-Za-z]))"#, insensitive: true) { match, _ in match.hasPrefix(",") && match.hasSuffix(",") ? ", " : " " }
        text = replace(text, #"(?:,\s*|\s+)(?:um+|uh+|er+m?|hmm+)\b([.!?]?)$"#, "$1", insensitive: true)
        text = replace(text, #"\b(the|a|an|to|of|in|on|at|for|with|and|or|but|that|this|we|i|it|is|was|are|be|have|had)\s+\1\b"#, "$1", insensitive: true)
        text = replace(text, #",\s*,+"#, ",")
        text = replace(text, #"\s+([.,!?;:])"#, "$1")
        text = replace(text, #"\s+"#, " ").trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = text.first, first.isLowercase { text = first.uppercased() + text.dropFirst() }
        text = transform(text, #"([.!?]\s+)([a-z])"#) { _, groups in groups[0] + groups[1].uppercased() }
        return applyCustomWords(text, hint: customWords).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    public static func applyCustomWords(_ text: String, hint: String) -> String {
        var result = text
        for raw in hint.components(separatedBy: CharacterSet(charactersIn: ",;\r\n")) {
            let entry = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if entry.isEmpty { continue }
            let parts = entry.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            let isReplacement = parts.count == 2 && !parts[1].isEmpty && !parts[0].isEmpty
            let find = isReplacement ? parts[0] : entry, replacement = isReplacement ? parts[1] : entry
            if find.isEmpty { continue }
            result = transform(result, #"(?<![\p{L}\p{N}_])"# + NSRegularExpression.escapedPattern(for: find) + #"(?![\p{L}\p{N}_])"#, insensitive: true) { _, _ in replacement }
        }
        return result
    }
    public static func forInsertion(_ text: String, trailingSpace: Bool) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "" : trimmed + (trailingSpace ? " " : "")
    }
}
