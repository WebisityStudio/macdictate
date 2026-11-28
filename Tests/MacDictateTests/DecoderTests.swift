import XCTest
@testable import MacDictateCore

final class DecoderTests: XCTestCase {
    func testVocabParsing() throws { let v = try ParakeetDecoder.loadVocab(["▁hello 0", "world 1", "<blk> 2", "bad"]); XCTAssertEqual(v.tokens, ["▁hello","world","<blk>"]); XCTAssertEqual(v.blankIndex, 2) }
    func testEmptyVocabRejected() { XCTAssertThrowsError(try ParakeetDecoder.loadVocab([])) }
    func testBlankRequired() { XCTAssertThrowsError(try ParakeetDecoder.loadVocab(["hello 0"])) }
    func testCurrencyBracketsAndPunctuationSurvive() throws {
        let tokens = ["▁Transfer", "▁£", "5", ",", "000", "▁[GBP]", "▁(not", "▁the", "▁current", "▁account)", ".", "▁$", "20", "▁€", "30", "<blk>"]
        let v = try ParakeetDecoder.loadVocab(tokens.enumerated().map { "\($0.element) \($0.offset)" })
        XCTAssertEqual(ParakeetDecoder.decodeTokens((0..<15).map(Int32.init), vocabulary: v), "Transfer £5,000 [GBP] (not the current account). $20 €30")
    }
    func testSpecialAndOutOfRangeTokensIgnored() throws {
        let v = try ParakeetDecoder.loadVocab(["▁Hello 0", "▁, 1", "▁world 2", "<unk> 3", "<blk> 4"])
        XCTAssertEqual(ParakeetDecoder.decodeTokens([-1,0,1,2,3,4,99], vocabulary: v), "Hello, world")
    }
    func testThreadCountMatchesWindows() { for (configured, processors, expected) in [(0,12,6),(0,8,4),(0,4,2),(0,2,2),(0,24,6),(3,12,3),(0,1,2)] { XCTAssertEqual(ParakeetDecoder.chooseThreadCount(configured: configured, processors: processors), expected) } }
    func testGreedyTokenLimit() { XCTAssertEqual(ParakeetDecoder.maxTokensPerStep, 10) }
    func testArgmaxTiesChooseFirstLikeGreedyDecoder() { XCTAssertEqual(ParakeetDecoder.argMax([2,2,1]), 0); XCTAssertEqual(ParakeetDecoder.argMax([]), 0) }

}
