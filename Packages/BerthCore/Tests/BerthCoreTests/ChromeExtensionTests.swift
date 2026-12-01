@testable import BerthCore
import CryptoKit
import Foundation
import Testing

struct ChromeExtensionTests {
    private let key = Data("berth-test-key".utf8)

    private func varint(_ value: Int) -> [UInt8] {
        value < 0x80 ? [UInt8(value)] : [UInt8(value & 0x7F | 0x80)] + varint(value >> 7)
    }

    private func field(_ number: Int, _ bytes: [UInt8]) -> [UInt8] {
        varint(number << 3 | 2) + varint(bytes.count) + bytes
    }

    private func crx3(keys: [Data], signing: Data) -> Data {
        let proofs = keys.flatMap { field(2, field(1, Array($0)) + field(2, [1, 2, 3])) }
        let crxID = Array(SHA256.hash(data: signing).prefix(16))
        let header = proofs + field(10_000, field(1, crxID))
        let length = header.count
        return Data("Cr24".utf8) + Data([3, 0, 0, 0, UInt8(length & 0xFF), UInt8(length >> 8), 0, 0]) + Data(header) + Data("PK-archive".utf8)
    }

    @Test func mapsKeyHashToChromeID() {
        #expect(ChromeExtension.id(forPublicKey: key) == "jmhoolnjagphmjiihpiolpebbnhnlncj")
        #expect(ChromeExtension.id(forManifestKey: key.base64EncodedString()) == "jmhoolnjagphmjiihpiolpebbnhnlncj")
    }

    @Test func crx3UsesTheKeyBehindTheSignedCrxID() throws {
        let other = Data("other-key".utf8)
        let package = try ChromeExtension.package(crx: crx3(keys: [other, key], signing: key))
        #expect(package.id == "jmhoolnjagphmjiihpiolpebbnhnlncj")
        #expect(package.archive == Data("PK-archive".utf8))
    }

    @Test func rejectsFilesThatAreNotCRX() {
        #expect(throws: ChromeExtension.InvalidPackage.self) { try ChromeExtension.package(crx: Data("PK\u{3}\u{4}".utf8)) }
    }
}
