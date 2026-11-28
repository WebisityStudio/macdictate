import XCTest
@testable import MacDictateCore

final class TextTests: XCTestCase {
    func testWindowsAnnotationParity00() { XCTAssertEqual(TranscriptText.stripAnnotations("Transfer 5,000 pounds [GBP] to the client's ISA (not the current account)."), "Transfer 5,000 pounds [GBP] to the client's ISA (not the current account).") }
    func testWindowsAnnotationParity01() { XCTAssertEqual(TranscriptText.stripAnnotations("Rates [see appendix B] apply."), "Rates [see appendix B] apply.") }
    func testWindowsAnnotationParity02() { XCTAssertEqual(TranscriptText.stripAnnotations("Options (a), (b) and (c)."), "Options (a), (b) and (c).") }
    func testWindowsAnnotationParity03() { XCTAssertEqual(TranscriptText.stripAnnotations("Call foo() now."), "Call foo() now.") }
    func testWindowsAnnotationParity04() { XCTAssertEqual(TranscriptText.stripAnnotations("This is *important* to note."), "This is *important* to note.") }
    func testWindowsAnnotationParity05() { XCTAssertEqual(TranscriptText.stripAnnotations("Multiply 2*3*4 please."), "Multiply 2*3*4 please.") }
    func testWindowsAnnotationParity06() { XCTAssertEqual(TranscriptText.stripAnnotations("Fees (music lessons included) apply."), "Fees (music lessons included) apply.") }
    func testWindowsAnnotationParity07() { XCTAssertEqual(TranscriptText.stripAnnotations("[BLANK_AUDIO]"), "") }
    func testWindowsAnnotationParity08() { XCTAssertEqual(TranscriptText.stripAnnotations(" [MUSIC] "), "") }
    func testWindowsAnnotationParity09() { XCTAssertEqual(TranscriptText.stripAnnotations("[ Silence ]"), "") }
    func testWindowsAnnotationParity10() { XCTAssertEqual(TranscriptText.stripAnnotations("[NO SPEECH]"), "") }
    func testWindowsAnnotationParity11() { XCTAssertEqual(TranscriptText.stripAnnotations("(speaking in foreign language)"), "") }
    func testWindowsAnnotationParity12() { XCTAssertEqual(TranscriptText.stripAnnotations("Hello [BLANK_AUDIO] world."), "Hello world.") }
    func testWindowsAnnotationParity13() { XCTAssertEqual(TranscriptText.stripAnnotations("Hello (coughing) world."), "Hello world.") }
    func testWindowsAnnotationParity14() { XCTAssertEqual(TranscriptText.stripAnnotations("I agree (laughs)."), "I agree.") }
    func testWindowsAnnotationParity15() { XCTAssertEqual(TranscriptText.stripAnnotations("Can you hear me (static)?"), "Can you hear me?") }
    func testWindowsAnnotationParity16() { XCTAssertEqual(TranscriptText.stripAnnotations("*sighs* Fine, let's go."), "Fine, let's go.") }
    func testWindowsAnnotationParity17() { XCTAssertEqual(TranscriptText.stripAnnotations("Well, *clears throat*, as I said."), "Well, as I said.") }
    func testWindowsAnnotationParity18() { XCTAssertEqual(TranscriptText.stripAnnotations("Hello. (laughs). Next point."), "Hello. Next point.") }
    func testWindowsAnnotationParity19() { XCTAssertEqual(TranscriptText.stripAnnotations("(upbeat music) Welcome back."), "Welcome back.") }
    func testWindowsAnnotationParity20() { XCTAssertEqual(TranscriptText.stripAnnotations("[Music playing] ♪ la la ♪"), "la la") }
    func testWindowsAnnotationParity21() { XCTAssertEqual(TranscriptText.stripAnnotations("Yes [ Silence ] [BLANK_AUDIO] no."), "Yes no.") }
    func testWindowsAnnotationParity22() { XCTAssertEqual(TranscriptText.stripAnnotations("Sign here (inaudible), then date it."), "Sign here, then date it.") }
    func testWindowsAnnotationParity23() { XCTAssertEqual(TranscriptText.stripAnnotations("  lots   of    spaces  "), "lots of spaces") }
    func testFillersAndStutter() {
        XCTAssertEqual(TranscriptText.tidy("Um, please send the report."), "Please send the report.")
        XCTAssertEqual(TranscriptText.tidy("We, uh, need to review the the numbers."), "We, need to review the numbers.")
        XCTAssertEqual(TranscriptText.tidy("Please send the quarterly report, erm."), "Please send the quarterly report.")
    }
    func testLexicalWordsRemain() { XCTAssertEqual(TranscriptText.tidy("Well, so we should check this. It is warm in summer."), "Well, so we should check this. It is warm in summer.") }
    func testSentenceCapitalisation() { XCTAssertEqual(TranscriptText.tidy("um, hello. please send it! thanks."), "Hello. Please send it! Thanks.") }
    func testCustomWordCasing() { XCTAssertEqual(TranscriptText.tidy("review gdpr for macdictate.", customWords: "GDPR, MacDictate"), "Review GDPR for MacDictate.") }
    func testCustomPhraseAndDollarReplacementLiteral() { XCTAssertEqual(TranscriptText.tidy("assist oh costs five pounds.", customWords: "assist oh=Assisto; five pounds=$5"), "Assisto costs $5.") }
    func testCustomWholeWordsOnly() { XCTAssertEqual(TranscriptText.applyCustomWords("art article ART", hint: "art=design"), "design article design") }
    func testTrailingSpace() { XCTAssertEqual(TranscriptText.forInsertion(" Hello. ", trailingSpace: true), "Hello. "); XCTAssertEqual(TranscriptText.forInsertion(" ", trailingSpace: true), ""); XCTAssertEqual(TranscriptText.forInsertion("Hello.", trailingSpace: false), "Hello.") }
}
