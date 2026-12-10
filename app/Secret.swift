// 앱과 훅이 서로를 확인하는 비밀 번호표. 켜질 때마다 새로 만들어 나만 읽는 파일(600)에 둔다.
// 번호표 자체는 통로로 보내지 않는다(보내면 가짜 앱이 따라 말할 수 있음). 번호표로 만든 서명(HMAC)만 주고받는다.
import Foundation
import CryptoKit

enum Secret {
    static var file: URL { NodiPaths.support.appendingPathComponent("token") }

    // 새 번호표를 만들어 저장한다. 실패하면 nil → 어떤 요청도 받지 않는다
    static func create() -> SymmetricKey? {
        let text = SymmetricKey(size: .bits256).withUnsafeBytes { $0.map { String(format: "%02x", $0) }.joined() }
        try? FileManager.default.createDirectory(at: NodiPaths.support, withIntermediateDirectories: true)
        let temp = NodiPaths.support.appendingPathComponent("token.new").path
        unlink(temp)
        let fd = open(temp, O_WRONLY | O_CREAT | O_EXCL, 0o600)      // 처음부터 나만 읽게 만든다
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        let bytes = Array(text.utf8)
        guard fchmod(fd, 0o600) == 0, write(fd, bytes, bytes.count) == bytes.count, rename(temp, file.path) == 0 else {
            unlink(temp); return nil
        }
        return SymmetricKey(data: Data(bytes))
    }

    private static func joined(_ parts: [Data]) -> Data { Data(parts.joined(separator: Data("\n".utf8))) }

    static func sign(_ key: SymmetricKey, _ parts: [Data]) -> String {
        HMAC<SHA256>.authenticationCode(for: joined(parts), using: key).map { String(format: "%02x", $0) }.joined()
    }
    static func verify(_ key: SymmetricKey, proof: String, _ parts: [Data]) -> Bool {
        let hex = Array(proof.utf8)
        guard hex.count == 64 else { return false }
        var code = Data()
        for i in stride(from: 0, to: 64, by: 2) {
            guard let byte = UInt8(String(decoding: hex[i...i + 1], as: UTF8.self), radix: 16) else { return false }
            code.append(byte)
        }
        return HMAC<SHA256>.isValidAuthenticationCode(code, authenticating: joined(parts), using: key)
    }
}
