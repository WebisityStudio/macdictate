import XCTest
import CryptoKit
@testable import MacDictateCore

final class ModelTests: XCTestCase {
    private var directory: URL!
    override func setUpWithError() throws { directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString); try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: directory) }
    private func fixture() throws -> [ModelFile] {
        try PilotModel.files.enumerated().map { index, pinned in
            let data = Data("fixture \(index)".utf8); try data.write(to: directory.appendingPathComponent(pinned.name))
            return .init(pinned.name, UInt64(data.count), SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
        }
    }
    func testAllFourFilesVerified() throws { XCTAssertEqual(PilotModel.verifyDirectory(directory, files: try fixture()).check, .ok) }
    func testEveryMissingFileFailsByName() throws {
        for index in 0..<4 {
            let files = try fixture(); try FileManager.default.removeItem(at: directory.appendingPathComponent(files[index].name))
            let result = PilotModel.verifyDirectory(directory, files: files)
            XCTAssertEqual(result.check, .missing); XCTAssertEqual(result.failedFile, files[index].name)
        }
    }
    func testEveryWrongSizeFails() throws {
        for index in 0..<4 {
            let files = try fixture(); try Data([1]).write(to: directory.appendingPathComponent(files[index].name))
            XCTAssertEqual(PilotModel.verifyDirectory(directory, files: files).check, .wrongSize)
        }
    }
    func testEverySameSizeWrongHashFails() throws {
        for index in 0..<4 {
            let files = try fixture(); try Data(repeating: 0, count: Int(files[index].size)).write(to: directory.appendingPathComponent(files[index].name))
            let result = PilotModel.verifyDirectory(directory, files: files)
            XCTAssertEqual(result.check, .wrongHash); XCTAssertEqual(result.failedFile, files[index].name)
        }
    }
    func testPinsMatchModelManifest() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("model.json"))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let source = try XCTUnwrap(json["source"] as? [String: Any])
        let revision = try XCTUnwrap(source["revision"] as? String)
        let manifestFiles = try XCTUnwrap(json["files"] as? [[String: Any]])
        XCTAssertEqual(PilotModel.files.count, 4)
        XCTAssertEqual(manifestFiles.count, PilotModel.files.count)
        for (pinned, entry) in zip(PilotModel.files, manifestFiles) {
            XCTAssertEqual(entry["fileName"] as? String, pinned.name)
            XCTAssertEqual((entry["sizeBytes"] as? NSNumber)?.uint64Value, pinned.size)
            XCTAssertEqual(entry["sha256"] as? String, pinned.sha256)
            let url = try XCTUnwrap(entry["url"] as? String)
            XCTAssertTrue(url.contains(revision))
            XCTAssertTrue(url.hasSuffix("/" + pinned.name))
        }
        XCTAssertEqual(PilotModel.files.reduce(UInt64(0)) { $0+$1.size }, 661_331_448)
    }
    func testMissingModelsRefuseEngineLoad() {
        let engine = ParakeetTranscriber(directory: directory)
        XCTAssertThrowsError(try engine.load()) { XCTAssertTrue($0 is ModelVerification) }
    }
    func testUnreadyEngineStillWipesSamples() {
        let samples = AudioSamples([0.4, 0.5])
        XCTAssertThrowsError(try ParakeetTranscriber(directory: directory).transcribe(samples, settings: AppSettings()))
        XCTAssertEqual(samples.count, 0); XCTAssertEqual(samples.pointer[0], 0)
    }
}
