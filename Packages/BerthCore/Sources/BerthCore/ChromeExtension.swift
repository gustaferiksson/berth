import CryptoKit
import Foundation

public enum ChromeExtension {
    public struct Package: Sendable, Equatable {
        public let id: String
        public let archive: Data
    }

    public struct InvalidPackage: Error, LocalizedError, Equatable {
        public let errorDescription: String?
    }

    public static func id(forPublicKey key: Data) -> String {
        SHA256.hash(data: key).prefix(16).map { byte in
            String([byte >> 4, byte & 0xF].map { Character(UnicodeScalar(UInt8(ascii: "a") + $0)) })
        }.joined()
    }

    public static func id(forManifestKey key: String) -> String? {
        Data(base64Encoded: key).map(id(forPublicKey:))
    }

    public static func package(crx data: Data) throws -> Package {
        let bytes = Array(data)
        guard bytes.count >= 12, bytes.prefix(4).elementsEqual("Cr24".utf8) else {
            throw InvalidPackage(errorDescription: "This is not a Chrome extension (.crx) file.")
        }

        let version = littleEndian(bytes, at: 4)
        let length = littleEndian(bytes, at: 8)
        if version == 2 {
            let signatureLength = littleEndian(bytes, at: 12)
            let keyEnd = 16 + length
            guard bytes.count >= keyEnd + signatureLength else { throw malformed }

            return Package(id: id(forPublicKey: Data(bytes[16..<keyEnd])), archive: Data(bytes[(keyEnd + signatureLength)...]))
        }
        guard version == 3, bytes.count >= 12 + length else {
            throw InvalidPackage(errorDescription: "Only CRX versions 2 and 3 are supported.")
        }

        let header = fields(Array(bytes[12..<(12 + length)]))
        let keys = header.filter { $0.number == 2 || $0.number == 3 }.compactMap { fields($0.bytes).first { $0.number == 1 }?.bytes }
        let signed = header.first { $0.number == 10_000 }.flatMap { fields($0.bytes).first { $0.number == 1 }?.bytes }
        let key = signed.map { crxID in keys.first { SHA256.hash(data: $0).prefix(16).elementsEqual(crxID) } } ?? keys.first
        guard let key else { throw malformed }

        return Package(id: id(forPublicKey: Data(key)), archive: Data(bytes[(12 + length)...]))
    }

    private static let malformed = InvalidPackage(errorDescription: "The .crx file is damaged.")

    private static func littleEndian(_ bytes: [UInt8], at offset: Int) -> Int {
        guard bytes.count >= offset + 4 else { return Int.max / 2 }

        return (0..<4).reduce(0) { $0 | Int(bytes[offset + $1]) << (8 * $1) }
    }

    private static func fields(_ bytes: [UInt8]) -> [(number: Int, bytes: [UInt8])] {
        var result: [(Int, [UInt8])] = []
        var index = 0
        func varint() -> Int? {
            var value = 0
            var shift = 0
            while index < bytes.count, shift < 63 {
                let byte = bytes[index]
                index += 1
                value |= Int(byte & 0x7F) << shift
                if byte & 0x80 == 0 { return value }

                shift += 7
            }
            return nil
        }
        while let tag = varint() {
            switch tag & 7 {
            case 0:
                guard varint() != nil else { return result }

            case 2:
                guard let length = varint(), length <= bytes.count - index else { return result }

                result.append((tag >> 3, Array(bytes[index..<(index + length)])))
                index += length

            default:
                return result
            }
        }
        return result
    }
}
