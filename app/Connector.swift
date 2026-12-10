// 연결 설정: Claude Code 설정 파일에 Nodi 항목만 넣고 빼기.
// 원칙: 다른 설정·훅은 그대로(순서·숫자 표기까지), 고치기 전에 원본 사본, 깨진 파일은 손대지 않는다.
import Foundation

enum NodiPaths {      // 시험할 때만 바꿔 끼운다
    static var support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Nodi")
    static var globalSettings = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/settings.json")
    static var hookFile: URL { support.appendingPathComponent("nodi_hook.py") }
    static var connectionsFile: URL { support.appendingPathComponent("connections.json") }
    static func folderSettings(_ folder: String) -> URL { URL(fileURLWithPath: folder).appendingPathComponent(".claude/settings.local.json") }
}

struct ConnectError: Error { let message: String }

// MARK: - 순서와 원래 표기를 지키는 엄격한 JSON
indirect enum JNode {
    case object([(String, JNode)])   // 열쇠는 파일에 적힌 그대로(따옴표 포함)
    case array([JNode])
    case raw(String)                 // 글자·숫자·true·false·null 원래 표기

    static func string(_ s: String) -> JNode {
        let d = (try? JSONSerialization.data(withJSONObject: s, options: [.fragmentsAllowed, .withoutEscapingSlashes])) ?? Data("\"\"".utf8)
        return .raw(String(decoding: d, as: UTF8.self))
    }
    static func decode(_ token: String) -> String? {
        (try? JSONSerialization.jsonObject(with: Data(token.utf8), options: .fragmentsAllowed)) as? String
    }
    var stringValue: String? { if case .raw(let t) = self { return JNode.decode(t) } else { return nil } }
    var members: [(String, JNode)]? { if case .object(let m) = self { return m } else { return nil } }
    var items: [JNode]? { if case .array(let a) = self { return a } else { return nil } }
    subscript(_ key: String) -> JNode? { members?.first { JNode.decode($0.0) == key }?.1 }

    // 열쇠 값을 바꾼다(nil이면 지운다). 없던 열쇠는 맨 뒤에 붙인다
    func setting(_ key: String, _ value: JNode?) -> JNode {
        var m = members ?? []
        if let i = m.firstIndex(where: { JNode.decode($0.0) == key }) {
            if let v = value { m[i].1 = v } else { m.remove(at: i) }
        } else if let v = value, case .raw(let k) = JNode.string(key) {
            m.append((k, v))
        }
        return .object(m)
    }

    func text(_ depth: Int = 0) -> String {
        let pad = String(repeating: "  ", count: depth + 1), end = String(repeating: "  ", count: depth)
        switch self {
        case .raw(let t): return t
        case .array(let a):
            return a.isEmpty ? "[]" : "[\n" + a.map { pad + $0.text(depth + 1) }.joined(separator: ",\n") + "\n" + end + "]"
        case .object(let m):
            return m.isEmpty ? "{}" : "{\n" + m.map { pad + $0.0 + ": " + $0.1.text(depth + 1) }.joined(separator: ",\n") + "\n" + end + "}"
        }
    }

    // 주석·끝 쉼표 등 표준에 어긋난 것은 모두 거부(nil)
    static func parse(_ data: Data) -> JNode? {
        var b = [UInt8](data)
        if b.starts(with: [0xEF, 0xBB, 0xBF]) { b.removeFirst(3) }
        guard String(bytes: b, encoding: .utf8) != nil else { return nil }
        var i = 0
        func space() { while i < b.count, [0x20, 0x09, 0x0A, 0x0D].contains(b[i]) { i += 1 } }
        func take(_ c: Character) -> Bool {
            space()
            guard i < b.count, b[i] == c.asciiValue! else { return false }
            i += 1; return true
        }
        func token() -> String? {
            space()
            let start = i
            guard i < b.count else { return nil }
            if b[i] == UInt8(ascii: "\"") {
                i += 1
                while i < b.count, b[i] != UInt8(ascii: "\"") { i += b[i] == UInt8(ascii: "\\") ? 2 : 1 }
                guard i < b.count else { return nil }
                i += 1
            } else {
                while i < b.count, !" \t\r\n,]}:".utf8.contains(b[i]) { i += 1 }
            }
            let t = String(decoding: b[start..<i], as: UTF8.self)
            let number = "^-?(0|[1-9][0-9]*)(\\.[0-9]+)?([eE][+-]?[0-9]+)?$"
            if t.hasPrefix("\"") { return decode(t) != nil ? t : nil }
            return ["true", "false", "null"].contains(t) || t.range(of: number, options: .regularExpression) != nil ? t : nil
        }
        func value(_ depth: Int) -> JNode? {
            guard depth < 200 else { return nil }
            if take("{") {
                var m: [(String, JNode)] = []
                if take("}") { return .object(m) }
                repeat {
                    guard let k = token(), k.hasPrefix("\""), take(":"), let v = value(depth + 1) else { return nil }
                    m.append((k, v))
                } while take(",")
                return take("}") ? .object(m) : nil
            }
            if take("[") {
                var a: [JNode] = []
                if take("]") { return .array(a) }
                repeat {
                    guard let v = value(depth + 1) else { return nil }
                    a.append(v)
                } while take(",")
                return take("]") ? .array(a) : nil
            }
            return token().map { .raw($0) }
        }
        let v = value(0)
        space()
        return i == b.count ? v : nil
    }
}

// MARK: - Nodi 훅 항목
enum ConnState: Equatable { case connected, partial, none, broken, missing }

enum HookConfig {
    static let marker = "nodi_hook.py"
    static let events = ["PermissionRequest", "Stop"]
    // 경로는 $HOME 기준(설정 파일에 사용자 이름이 남지 않음). 파일이 없으면 아무것도 하지 않는다
    // (파이썬이 "파일 없음"으로 끝나면 Claude Code가 거부로 받아들이므로 반드시 먼저 확인)
    static let script = "\"$HOME/Library/Application Support/Nodi/nodi_hook.py\""
    static func command(_ event: String) -> String {
        "if [ -f \(script) ]; then /usr/bin/python3 \(script)\(event == "Stop" ? " done" : ""); fi"
    }

    static func read(_ file: URL) throws -> JNode {
        guard FileManager.default.fileExists(atPath: file.path) else { return .object([]) }
        let broken = ConnectError(message: L("The settings file is broken or unreadable, so it was left untouched:\n%@", file.path))
        guard let d = try? Data(contentsOf: file) else { throw broken }
        if String(decoding: d, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .object([]) }
        guard let root = JNode.parse(d), let m = root.members else { throw broken }
        let hooks = m.filter { JNode.decode($0.0) == "hooks" }
        guard hooks.count <= 1 else { throw broken }
        if let h = hooks.first?.1 {
            guard h.members != nil else { throw broken }
            for e in events where h[e] != nil && h[e]!.items == nil { throw broken }
        }
        return root
    }

    static func isNodi(_ hook: JNode) -> Bool { hook["command"]?.stringValue?.contains(marker) ?? false }
    static func has(_ root: JNode, _ event: String) -> Bool {
        (root["hooks"]?[event]?.items ?? []).contains { ($0["hooks"]?.items ?? []).contains(where: isNodi) }
    }

    static func state(_ file: URL) -> ConnState {
        guard let root = try? read(file) else { return .broken }
        let n = events.filter { has(root, $0) }.count
        return n == events.count ? .connected : (n == 0 ? .none : .partial)
    }

    // Nodi 항목만 뺀 설정. 그 때문에 비게 된 묶음만 함께 지운다
    static func removing(_ root: JNode) -> JNode {
        guard var hooks = root["hooks"] else { return root }
        var touched = false
        for e in events {
            guard let groups = hooks[e]?.items else { continue }
            var changed = false
            let kept: [JNode] = groups.compactMap { g in
                guard let hs = g["hooks"]?.items, hs.contains(where: isNodi) else { return g }
                changed = true
                let rest = hs.filter { !isNodi($0) }
                return rest.isEmpty ? nil : g.setting("hooks", .array(rest))
            }
            if changed { touched = true; hooks = hooks.setting(e, kept.isEmpty ? nil : .array(kept)) }
        }
        guard touched else { return root }
        return root.setting("hooks", hooks.members!.isEmpty ? nil : hooks)
    }

    static func adding(_ root: JNode) -> JNode {
        let clean = removing(root)          // 옛 Nodi 항목이 있으면 갈아 끼운다(말풍선 두 번 방지)
        var hooks = clean["hooks"] ?? .object([])
        for e in events {
            let hook = JNode.object([])
                .setting("type", .string("command"))
                .setting("command", .string(command(e)))
                .setting("timeout", .raw(e == "Stop" ? "5" : "130"))
            let group = JNode.object([]).setting("hooks", .array([hook]))
            hooks = hooks.setting(e, .array((hooks[e]?.items ?? []) + [group]))
        }
        return clean.setting("hooks", hooks)
    }

    static func connect(_ file: URL) throws {
        guard FileManager.default.fileExists(atPath: NodiPaths.hookFile.path) else {
            throw ConnectError(message: L("Couldn't create the connection file (nodi_hook.py). Restart Nodi."))
        }
        let root = try read(file)
        try write(adding(root), to: file, before: root)
    }
    static func disconnect(_ file: URL) throws {
        let root = try read(file)
        guard events.contains(where: { has(root, $0) }) else { return }
        try write(removing(root), to: file, before: root)
    }

    private static func write(_ root: JNode, to link: URL, before: JNode) throws {
        let fm = FileManager.default
        let file = link.resolvingSymlinksInPath()      // 바로가기 파일이면 원래 파일을 고친다
        do {
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            var perms: Any?
            if fm.fileExists(atPath: file.path) {
                perms = try fm.attributesOfItem(atPath: file.path)[.posixPermissions]
                let backup = link.appendingPathExtension("nodi-backup")
                // 사본은 Nodi를 넣기 전 모습을 남긴다(이미 넣은 파일로는 덮어쓰지 않음)
                if !fm.fileExists(atPath: backup.path) || !events.contains(where: { has(before, $0) }) {
                    let original = try Data(contentsOf: file)
                    try original.write(to: backup, options: .atomic)
                    if let p = perms { try fm.setAttributes([.posixPermissions: p], ofItemAtPath: backup.path) }
                }
            }
            try Data((root.text() + "\n").utf8).write(to: file, options: .atomic)
            if let p = perms { try fm.setAttributes([.posixPermissions: p], ofItemAtPath: file.path) }
        } catch {
            throw ConnectError(message: L("Couldn't save the settings file:\n%@\n%@", file.path, error.localizedDescription))
        }
    }
}

// MARK: - 연결한 폴더 목록과 훅 파일 설치
enum Connections {
    static func load() -> [String] {
        guard let d = try? Data(contentsOf: NodiPaths.connectionsFile),
              let a = try? JSONSerialization.jsonObject(with: d) as? [String] else { return [] }
        return a
    }
    static func save(_ folders: [String]) {
        try? FileManager.default.createDirectory(at: NodiPaths.support, withIntermediateDirectories: true)
        if let d = try? JSONSerialization.data(withJSONObject: folders, options: [.withoutEscapingSlashes]) {
            try? d.write(to: NodiPaths.connectionsFile, options: .atomic)
        }
    }
    static func state(_ folder: String) -> ConnState {
        var dir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder, isDirectory: &dir), dir.boolValue else { return .missing }
        return HookConfig.state(NodiPaths.folderSettings(folder))
    }
    static var connectedCount: Int { load().filter { state($0) == .connected }.count }
    static var globalOn: Bool { HookConfig.state(NodiPaths.globalSettings) == .connected }

    static func add(_ folder: String) throws {
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        if folder == home || folder == "/" {
            throw ConnectError(message: L("The home folder itself can't be added. Pick a working folder, or use \"Turn on for all Claude Code sessions\" below."))
        }
        try HookConfig.connect(NodiPaths.folderSettings(folder))
        let list = load()
        if !list.contains(folder) { save(list + [folder]) }
    }
    static func remove(_ folder: String) throws {
        if state(folder) != .missing { try HookConfig.disconnect(NodiPaths.folderSettings(folder)) }
        save(load().filter { $0 != folder })
    }

    // 앱 안의 훅 파일을 고정 위치에 둔다(앱을 옮겨도 연결이 유지됨). 내용이 다를 때만 새로 쓴다
    @discardableResult
    static func installHook() -> Bool {
        let fm = FileManager.default
        var sources: [URL] = []
        if let r = Bundle.main.resourceURL { sources.append(r.appendingPathComponent("nodi_hook.py")) }
        if let e = Bundle.main.executableURL {     // 개발용 실행 파일(build/Nodi)
            sources.append(e.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("hook/nodi_hook.py"))
        }
        if let src = sources.first(where: { fm.fileExists(atPath: $0.path) }), let d = try? Data(contentsOf: src),
           d != (try? Data(contentsOf: NodiPaths.hookFile)) {
            try? fm.createDirectory(at: NodiPaths.support, withIntermediateDirectories: true)
            try? d.write(to: NodiPaths.hookFile, options: .atomic)
        }
        return fm.fileExists(atPath: NodiPaths.hookFile.path)
    }
}
