import Foundation
import CryptoKit

public enum ModelCheck: String, Codable { case ok, missing, wrongSize, wrongHash, unreadable }
public struct ModelFile: Equatable {
    public let name: String
    public let size: UInt64
    public let sha256: String
    public init(_ name: String, _ size: UInt64, _ sha256: String) { self.name = name; self.size = size; self.sha256 = sha256 }
}
public struct ModelVerification: Equatable, Error, LocalizedError {
    public let check: ModelCheck
    public let failedFile: String?
    public var errorDescription: String? {
        if check == .ok { return "All 4 speech model files match their approved checksums." }
        return "The speech model file \(failedFile ?? "") is \(check == .missing ? "missing" : check == .unreadable ? "unreadable" : "damaged or not the approved file"). Reinstall the complete MacDictate app."
    }
}
public enum PilotModel {
    public static let displayName = "Parakeet TDT 0.6B v2 (INT8 ONNX)"
    public static let encoderHash = "3e0581fda6ab843888b51e56d7ee78b6d5bc3237ec113af1f732d1d5286aa155"
    public static let files: [ModelFile] = [
        .init("nemo128.onnx", 139_764, "a9fde1486ebfcc08f328d75ad4610c67835fea58c73ba57e3209a6f6cf019e9f"),
        .init("encoder-model.int8.onnx", 652_184_014, encoderHash),
        .init("decoder_joint-model.int8.onnx", 8_998_286, "a449f49acd68979d418651dd2dcb737cc0f1bf0225e009e29ee326354edbf7d3"),
        .init("vocab.txt", 9_384, "ec182b70dd42113aff6c5372c75cac58c952443eb22322f57bbd7f53977d497d")
    ]
    public static var defaultDirectory: URL { (Bundle.main.resourceURL ?? Bundle.main.bundleURL).appendingPathComponent("models", isDirectory: true) }
    public static func verifyDirectory(_ directory: URL, files: [ModelFile] = files) -> ModelVerification {
        for file in files {
            let result = verifyFile(directory.appendingPathComponent(file.name), expected: file)
            if result != .ok { return .init(check: result, failedFile: file.name) }
        }
        return .init(check: .ok, failedFile: nil)
    }
    public static func verifyFile(_ url: URL, expected: ModelFile) -> ModelCheck {
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard (attributes[.size] as? NSNumber)?.uint64Value == expected.size else { return .wrongSize }
            let file = try FileHandle(forReadingFrom: url); defer { try? file.close() }
            var hasher = SHA256()
            while let data = try file.read(upToCount: 1 << 20), !data.isEmpty { hasher.update(data: data) }
            return hasher.finalize().map { String(format: "%02x", $0) }.joined() == expected.sha256.lowercased() ? .ok : .wrongHash
        } catch { return .unreadable }
    }
}
