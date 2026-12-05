import Foundation
import CryptoKit
import CommonCrypto

/// 两个平台登录和上传要用到的摘要算法。
///
/// MyWhoosh 的密码是明文传的，但 COROS 要求 `md5(密码)`；
/// 高驰的 OSS 上传签名要 HMAC-SHA1，S3 要 HMAC-SHA256，FIT 打包还要 CRC32。
/// 全部用系统 CryptoKit，不引第三方库。
enum SportsCrypto {

    // MARK: - 摘要

    static func md5Hex(_ data: Data) -> String {
        Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func md5Hex(_ text: String) -> String {
        md5Hex(Data(text.utf8))
    }

    static func md5Base64(_ data: Data) -> String {
        Data(Insecure.MD5.hash(data: data)).base64EncodedString()
    }

    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func sha256Hex(_ text: String) -> String {
        sha256Hex(Data(text.utf8))
    }

    // MARK: - HMAC

    static func hmacSHA256(key: Data, message: Data) -> Data {
        hmac(key: key, message: message, blockSize: 64) { Data(SHA256.hash(data: $0)) }
    }

    static func hmacSHA256Hex(key: Data, message: String) -> String {
        hmacSHA256(key: key, message: Data(message.utf8))
            .map { String(format: "%02x", $0) }.joined()
    }

    /// 阿里云 OSS 的 V1 签名：HMAC-SHA1 后 base64。
    static func hmacSHA1Base64(key: Data, message: String) -> String {
        let digest = hmac(key: key, message: Data(message.utf8), blockSize: 64) {
            Data(Insecure.SHA1.hash(data: $0))
        }
        return digest.base64EncodedString()
    }

    /// RFC 2104。CryptoKit 只有 `HMAC<SHA256>`，没有 SHA-1 版本，所以统一手写。
    private static func hmac(
        key: Data,
        message: Data,
        blockSize: Int,
        hash: (Data) -> Data
    ) -> Data {
        var normalized = key
        if normalized.count > blockSize {
            normalized = hash(normalized)
        }
        if normalized.count < blockSize {
            normalized.append(contentsOf: [UInt8](repeating: 0, count: blockSize - normalized.count))
        }
        var innerPad = Data(capacity: blockSize)
        var outerPad = Data(capacity: blockSize)
        for byte in normalized {
            innerPad.append(byte ^ 0x36)
            outerPad.append(byte ^ 0x5c)
        }
        var inner = Data(capacity: blockSize + message.count)
        inner.append(innerPad)
        inner.append(message)
        let innerDigest = hash(inner)

        var outer = Data(capacity: blockSize + innerDigest.count)
        outer.append(outerPad)
        outer.append(innerDigest)
        return hash(outer)
    }

    // MARK: - CRC32

    private static let crcTable: [UInt32] = (0..<256).map { index -> UInt32 in
        var value = UInt32(index)
        for _ in 0..<8 {
            value = (value & 1) == 1 ? (0xEDB8_8320 ^ (value >> 1)) : (value >> 1)
        }
        return value
    }

    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }

    // MARK: - CryptoJS 兼容加密

    /// 复现 CryptoJS 的 `AES.encrypt(text, passphrase)`。
    ///
    /// MyWhoosh 网页把请求体按这个格式加密后再发出去，服务端照同一套规则解。
    /// 格式沿用 OpenSSL：随机 8 字节 salt → EVP_BytesToKey(MD5, 1 轮) 派生
    /// 32 字节 key 和 16 字节 IV → AES-256-CBC + PKCS7 → base64("Salted__" + salt + 密文)。
    static func cryptoJSAES(_ text: String, passphrase: String) -> String? {
        let salt = Data((0..<8).map { _ in UInt8.random(in: 0...255) })
        let pass = Data(passphrase.utf8)

        var derived = Data()
        var block = Data()
        while derived.count < 48 {
            block = md5Data(block + pass + salt)
            derived.append(block)
        }
        let key = Data(derived.prefix(32))
        let iv = Data(derived.suffix(16))

        let plain = Data(text.utf8)
        var output = Data(count: plain.count + kCCBlockSizeAES128)
        let capacity = output.count
        var moved = 0
        let status = output.withUnsafeMutableBytes { out in
            plain.withUnsafeBytes { input in
                key.withUnsafeBytes { keyBytes in
                    iv.withUnsafeBytes { ivBytes in
                        CCCrypt(
                            CCOperation(kCCEncrypt),
                            CCAlgorithm(kCCAlgorithmAES),
                            CCOptions(kCCOptionPKCS7Padding),
                            keyBytes.baseAddress, key.count, ivBytes.baseAddress,
                            input.baseAddress, plain.count,
                            out.baseAddress, capacity, &moved)
                    }
                }
            }
        }
        guard status == kCCSuccess else { return nil }

        var payload = Data("Salted__".utf8)
        payload.append(salt)
        payload.append(output.prefix(moved))
        return payload.base64EncodedString()
    }

    private static func md5Data(_ data: Data) -> Data {
        Data(Insecure.MD5.hash(data: data))
    }
}

/// 高驰要求把 FIT 包成单文件 zip 再传到对象存储。
///
/// 用 store 模式（不压缩），因为 FIT 本身已经是二进制，压缩收益很低，
/// 而且无压缩的 zip 结构简单，不用引 zlib。
enum ZipPacker {

    static func singleFile(_ content: Data, entryName: String, date: Date = Date()) -> Data {
        var entries: [(name: Data, body: Data, crc: UInt32, isDirectory: Bool, flags: UInt16)] = []

        if let slash = entryName.lastIndex(of: "/") {
            let dirName = String(entryName[entryName.startIndex...slash])
            let nameData = Data(dirName.utf8)
            entries.append((nameData, Data(), 0, true, flags(for: nameData)))
        }

        let fileData = Data(entryName.utf8)
        entries.append((fileData, content, SportsCrypto.crc32(content), false, flags(for: fileData)))

        let localSize = entries.reduce(0) { $0 + 30 + $1.name.count + $1.body.count }
        let centralSize = entries.reduce(0) { $0 + 46 + $1.name.count }
        var out = Data(capacity: localSize + centralSize + 22)

        let dos = dosDateTime(date)
        var offsets: [Int] = []

        for entry in entries {
            offsets.append(out.count)
            out.append(uint32: 0x0403_4B50)          // 本地文件头签名
            out.append(uint16: 10)                   // version needed
            out.append(uint16: entry.flags)
            out.append(uint16: 0)                    // store
            out.append(uint16: dos.time)
            out.append(uint16: dos.date)
            out.append(uint32: entry.crc)
            out.append(uint32: UInt32(entry.body.count))
            out.append(uint32: UInt32(entry.body.count))
            out.append(uint16: UInt16(entry.name.count))
            out.append(uint16: 0)                    // extra 长度
            out.append(entry.name)
            out.append(entry.body)
        }

        let centralStart = out.count

        for (index, entry) in entries.enumerated() {
            out.append(uint32: 0x0201_4B50)          // 中央目录签名
            out.append(uint16: 20)                   // version made by
            out.append(uint16: 10)
            out.append(uint16: entry.flags)
            out.append(uint16: 0)
            out.append(uint16: dos.time)
            out.append(uint16: dos.date)
            out.append(uint32: entry.crc)
            out.append(uint32: UInt32(entry.body.count))
            out.append(uint32: UInt32(entry.body.count))
            out.append(uint16: UInt16(entry.name.count))
            out.append(uint16: 0)                    // extra
            out.append(uint16: 0)                    // comment
            out.append(uint16: 0)                    // disk number
            out.append(uint16: 0)                    // internal attrs
            out.append(uint32: entry.isDirectory ? 0x10 : 0)  // external attrs
            out.append(uint32: UInt32(offsets[index]))
            out.append(entry.name)
        }

        out.append(uint32: 0x0605_4B50)              // EOCD
        out.append(uint16: 0)
        out.append(uint16: 0)
        out.append(uint16: UInt16(entries.count))
        out.append(uint16: UInt16(entries.count))
        out.append(uint32: UInt32(centralSize))
        out.append(uint32: UInt32(centralStart))
        out.append(uint16: 0)

        return out
    }

    private static func flags(for name: Data) -> UInt16 {
        name.contains { $0 >= 128 } ? 0x0800 : 0
    }

    private static func dosDateTime(_ date: Date) -> (time: UInt16, date: UInt16) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = parts.year ?? 2024
        guard year >= 1980 else { return (0, 1 << 5 | 1) }
        let time = UInt16((parts.hour ?? 0) << 11 | (parts.minute ?? 0) << 5 | ((parts.second ?? 0) >> 1))
        let day = UInt16((year - 1980) << 9 | (parts.month ?? 1) << 5 | (parts.day ?? 1))
        return (time, day)
    }
}

private extension Data {
    mutating func append(uint16 value: UInt16) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
    }

    mutating func append(uint32 value: UInt32) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
        append(UInt8((value >> 16) & 0xFF))
        append(UInt8((value >> 24) & 0xFF))
    }
}
