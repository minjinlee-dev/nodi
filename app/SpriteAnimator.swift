// Nodi 스프라이트 애니메이션 엔진.
// 이 파일은 "그림 읽기 + 동작 재생 규칙"만 안다. 허용 요청 같은 앱 상황은 모른다(Nodi.swift가 연결).
// 동작 정보는 Nodi_Assets/config/animations.json 에서 읽는다.
import Foundation
import ImageIO
import CoreGraphics

// MARK: - 설정 (JSON)
struct AnimConfig: Decodable {
    var label: String
    var sheet: String
    var frames: [Int]
    var fps: Double
    var mode: String                  // loop | once | hold | static
    var priority: Int
    var startPose: String
    var endPose: String
    var introCount: Int?
    var loopPose: String?
    var pingpong: Bool?
    var outro: [Int]?
    var gapMs: [Int]?
    var queueIfBusy: Bool?
    var offsets: [String: [Double]]?
    var note: String?
}
struct TransitionRule: Decodable { var play: String?; var crossfadeMs: Int? }
struct AppSettings: Decodable {
    var sleepAfterMinutes: Double
    var hurrySeconds: Double
    var anxiousCount: Int
    var questionNudgeSeconds: Double
    var trackRadius: Double
    var trackReleaseMs: Int
}
struct TestSeq: Decodable { var name: String; var steps: [String] }
struct SpriteConfig: Decodable {
    var frameSize: Int
    var columns: Int
    var displaySize: Double
    var crossfadeMs: Int
    var order: [String]
    var animations: [String: AnimConfig]
    var transitions: [String: TransitionRule]
    var gaze: [String: [Int]]
    var app: AppSettings
    var testSequences: [TestSeq]
}

// MARK: - 그림 보관 (시트는 한 번만 읽고, 칸은 시트를 공유)
final class SpriteLibrary {
    let cfg: SpriteConfig
    let dir: URL
    private var sheets: [String: CGImage] = [:]
    private var frames: [String: CGImage] = [:]

    init(assets: URL) throws {
        dir = assets
        let data = try Data(contentsOf: assets.appendingPathComponent("config/animations.json"))
        cfg = try JSONDecoder().decode(SpriteConfig.self, from: data)
    }

    /// 그림 폴더 찾기: 환경변수 NODI_ASSETS → 실행 파일 옆(../Nodi_Assets) → 현재 폴더
    static func locate() -> URL? {
        var cands: [URL] = []
        if let e = ProcessInfo.processInfo.environment["NODI_ASSETS"] { cands.append(URL(fileURLWithPath: e)) }
        if let res = Bundle.main.resourceURL { cands.append(res.appendingPathComponent("Nodi_Assets")) }   // Nodi.app 안
        if let exe = Bundle.main.executableURL {
            cands.append(exe.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Nodi_Assets"))
        }
        cands.append(URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Nodi_Assets"))
        return cands.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("config/animations.json").path) }
    }

    /// 시작할 때 모든 칸을 미리 준비(처음 보일 때 끊김 방지)
    func preload() {
        for a in cfg.animations.values { for f in a.frames + (a.outro ?? []) { _ = frame(a.sheet, f) } }
    }

    func frame(_ sheet: String, _ index: Int) -> CGImage? {
        let key = "\(sheet)#\(index)"
        if let f = frames[key] { return f }
        if sheets[sheet] == nil {
            let url = dir.appendingPathComponent("spritesheets/\(sheet)")
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let raw = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
            // 한 번에 풀어 메모리 그림으로 만든다(안 그러면 칸을 자를 때마다 PNG를 다시 푼다)
            let cs = CGColorSpaceCreateDeviceRGB()
            guard let ctx = CGContext(data: nil, width: raw.width, height: raw.height, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                  (ctx.draw(raw, in: CGRect(x: 0, y: 0, width: raw.width, height: raw.height)), true).1,
                  let img = ctx.makeImage() else { return nil }
            sheets[sheet] = img
        }
        guard let sh = sheets[sheet] else { return nil }
        let fs = cfg.frameSize
        let r = CGRect(x: (index % cfg.columns) * fs, y: (index / cfg.columns) * fs, width: fs, height: fs)
        guard let f = sh.cropping(to: r) else { return nil }
        frames[key] = f
        return f
    }
}

// MARK: - 재생 컨트롤러
final class SpriteController {
    enum Phase { case intro, loop, outro }
    final class Play {
        let name: String, cfg: AnimConfig, isBase: Bool
        var isTransition = false
        var phase: Phase = .intro
        var seq: [Int] = []
        var i = 0, dir = 1
        var holding = false
        init(_ n: String, _ c: AnimConfig, base: Bool) { name = n; cfg = c; isBase = base }
    }

    let lib: SpriteLibrary
    var cfg: SpriteConfig { lib.cfg }
    /// (그림, 보정, 페이드 초) — 화면에 그리는 쪽이 정함
    var render: ((CGImage?, CGPoint, Double) -> Void)?
    var onLog: ((String) -> Void)?
    var speed = 1.0                       // 시험용 배속

    private(set) var base = "idle"
    private(set) var current: Play?
    private(set) var pose = "sit"
    private(set) var holdingSince: Date?
    private var timer: Timer?
    private var after: (String, Bool)?
    private var queued: [String] = []
    private var gazeKey = "center"
    private var gazeCount: [String: Int] = [:]

    init(library: SpriteLibrary) { lib = library }

    var isHolding: Bool { current?.holding == true }
    var currentName: String? { current?.name }

    private func log(_ s: String) { onLog?(s) }

    // MARK: 공개 API
    /// 지속되는 기본 동작(앱 상태가 유지되는 동안). 낮은 동작이 높은 한 번짜리를 끊지 않는다.
    func setBase(_ name: String) {
        guard let nc = cfg.animations[name] else { return }
        if base == name, let c = current, c.isBase, c.name == name { return }
        base = name
        guard let cur = current else { start(name, isBase: true); return }
        if cur.isTransition {
            if nc.priority > cur.cfg.priority { after = nil; start(name, isBase: true) } else { after = (name, true) }
            return
        }
        if cur.isBase {
            if cur.phase != .outro, let out = cur.cfg.outro, !out.isEmpty {   // 반복을 끝낼 때 마무리 칸
                cur.phase = .outro; cur.seq = out; cur.i = 0
                pose = cur.cfg.endPose
                after = (name, true)
                log("마무리: \(cur.name)")
                show(cur, fade: 0); schedule(cur)
            } else if cur.phase == .outro {
                after = (name, true)
            } else {
                start(name, isBase: true)
            }
        } else if nc.priority > cur.cfg.priority {
            start(name, isBase: true)
        }   // 아니면 한 번짜리가 끝난 뒤 기본으로 돌아감
    }

    /// 한 번 재생하고 기본으로 돌아가는 동작. 우선순위가 낮으면 무시(또는 대기).
    func playOnce(_ name: String) {
        guard let c = cfg.animations[name] else { return }
        if let cur = current {
            if cur.isBase && cur.phase == .outro { after = (name, false); return }   // 마무리 뒤에 재생
            if !cur.isBase {
                if c.priority >= cur.cfg.priority { start(name, isBase: false) }
                else if c.queueIfBusy == true { if !queued.contains(name) && queued.count < 2 { queued.append(name); log("대기열: \(name)") } }
                else { log("무시(우선순위): \(name)") }
                return
            }
            if let bc = cfg.animations[cur.name], c.priority < bc.priority { log("무시(우선순위): \(name)"); return }
        }
        start(name, isBase: false)
    }

    /// 질문이 계속 남아 있을 때 한 번 더 보여 주기
    func restartBase() {
        guard let c = current, c.isBase, c.cfg.mode == "hold" else { return }
        start(base, isBase: true, transition: false)
    }

    /// 시험용: 우선순위와 상관없이 바로 재생
    func testPlay(_ name: String) {
        guard let c = cfg.animations[name] else { return }
        queued.removeAll(); after = nil
        if c.mode == "once" { base = "idle"; start(name, isBase: false) }
        else { base = name; start(name, isBase: true) }
    }

    func setGaze(_ dir: String) {
        gazeKey = dir
        if let c = current, c.name == "tracking" { show(c, fade: 0) }
    }

    // MARK: 시작·전환
    private func start(_ name: String, isBase: Bool, transition: Bool = true) {
        guard let c = cfg.animations[name] else { return }
        timer?.invalidate(); timer = nil
        after = nil
        var fade = 0.0
        if transition, c.startPose != "any", c.startPose != pose {
            let key = "\(pose)->\(c.startPose)"
            let rule = cfg.transitions[key]
            if let t = rule?.play, t != name, cfg.animations[t] != nil {
                log("전환 \(key): \(t) 먼저")
                begin(t, isBase: false, transitionAnim: true, fade: 0)
                after = (name, isBase)
                return
            }
            fade = Double(rule?.crossfadeMs ?? cfg.crossfadeMs) / 1000
            log("전환 \(key): 부드럽게 섞기")
        } else if transition, c.startPose == "any", pose != "sit" {
            fade = Double(cfg.crossfadeMs) / 1000
        }
        begin(name, isBase: isBase, transitionAnim: false, fade: fade)
    }

    private func begin(_ name: String, isBase: Bool, transitionAnim: Bool, fade: Double) {
        let c = cfg.animations[name]!
        let p = Play(name, c, base: isBase)
        p.isTransition = transitionAnim
        let n = min(c.introCount ?? 0, c.frames.count)
        if c.mode == "loop" && n > 0 { p.phase = .intro; p.seq = Array(c.frames[0..<n]) }
        else if c.mode == "loop" { p.phase = .loop; p.seq = c.frames }
        else { p.phase = .intro; p.seq = c.frames }
        p.i = 0
        pose = p.phase == .loop ? (c.loopPose ?? c.startPose) : c.startPose
        current = p
        holdingSince = nil
        log("재생: \(name)")
        show(p, fade: fade)
        schedule(p)
    }

    // MARK: 그리기·시간
    private func show(_ p: Play, fade: Double) {
        var f = p.seq.isEmpty ? 0 : p.seq[min(p.i, p.seq.count - 1)]
        if p.cfg.mode == "static", p.name == "tracking", let g = cfg.gaze[gazeKey], !g.isEmpty {
            let k = gazeCount[gazeKey, default: 0]; gazeCount[gazeKey] = k + 1
            f = g[k % g.count]
        }
        var off = CGPoint.zero
        if let o = p.cfg.offsets?[String(f)], o.count == 2 { off = CGPoint(x: o[0], y: o[1]) }
        render?(lib.frame(p.cfg.sheet, f), off, fade)
    }

    private func schedule(_ p: Play, delay: TimeInterval? = nil) {
        timer?.invalidate(); timer = nil
        if p.cfg.mode == "static" { p.holding = true; return }
        let d = (delay ?? (1.0 / max(1, p.cfg.fps))) / max(0.1, speed)
        let t = Timer(timeInterval: d, repeats: false) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        guard let p = current else { return }
        switch p.phase {
        case .intro, .outro:
            if p.i + 1 < p.seq.count { p.i += 1; show(p, fade: 0); schedule(p); return }
            if p.phase == .intro, p.cfg.mode == "loop" {                  // 앞부분 끝 → 반복 구간
                let n = min(p.cfg.introCount ?? 0, p.cfg.frames.count)
                p.phase = .loop; p.seq = Array(p.cfg.frames[n...]); p.i = 0; p.dir = 1
                pose = p.cfg.loopPose ?? p.cfg.startPose
                show(p, fade: 0); schedule(p); return
            }
            if p.phase == .intro, p.cfg.mode == "hold" {                 // 마지막 칸에서 멈춤(다시 그리지 않음)
                p.holding = true; holdingSince = Date(); pose = p.cfg.endPose; timer = nil; log("유지: \(p.name)"); return
            }
            finish(p)
        case .loop:
            var gap = false
            if p.cfg.pingpong == true, p.seq.count > 1 {
                let nx = p.i + p.dir
                if nx < 0 || nx >= p.seq.count { p.dir = -p.dir; p.i += p.dir } else { p.i = nx }
            } else {
                let nx = p.i + 1
                if nx >= p.seq.count { p.i = 0; gap = p.cfg.gapMs != nil } else { p.i = nx }
            }
            show(p, fade: 0)
            if gap, let g = p.cfg.gapMs, g.count == 2 {
                schedule(p, delay: Double(Int.random(in: g[0]...max(g[0], g[1]))) / 1000)   // 쉬는 동안 다시 그리지 않음
            } else { schedule(p) }
        }
    }

    private func finish(_ p: Play) {
        timer?.invalidate(); timer = nil
        pose = p.cfg.endPose
        if let a = after { after = nil; start(a.0, isBase: a.1); return }
        if !queued.isEmpty { let n = queued.removeFirst(); start(n, isBase: false); return }
        log("끝: \(p.name) → 기본(\(base))")
        start(base, isBase: true)
    }
}

// MARK: - 시험 순서 실행기 (오른쪽 클릭 메뉴와 --selftest가 같이 씀)
final class SequenceRunner {
    let sprite: SpriteController
    private var steps: [String] = []
    private var done: (() -> Void)?
    private var work: DispatchWorkItem?
    var running = false
    init(_ s: SpriteController) { sprite = s }

    func run(_ steps: [String], speed: Double = 1, done: (() -> Void)? = nil) {
        cancel(); self.steps = steps; self.done = done; running = true
        sprite.speed = speed
        next(speed)
    }
    func cancel() { work?.cancel(); running = false; steps = [] }
    private func next(_ speed: Double) {
        guard running else { return }
        guard !steps.isEmpty else { running = false; sprite.speed = 1; done?(); return }
        let s = steps.removeFirst()
        let parts = s.split(separator: ":", maxSplits: 1).map(String.init)
        let cmd = parts[0], arg = parts.count > 1 ? parts[1] : ""
        switch cmd {
        case "base": sprite.setBase(arg)
        case "once": sprite.playOnce(arg)
        case "gaze": sprite.setGaze(arg)
        case "wait":
            let w = DispatchWorkItem { [weak self] in self?.next(speed) }
            work = w
            DispatchQueue.main.asyncAfter(deadline: .now() + (Double(arg) ?? 0) / 1000 / speed, execute: w)
            return
        default: break
        }
        next(speed)
    }
}

// MARK: - 화면 없이 연결 규칙을 확인하는 자체 시험 (nodi --selftest)
func runSelfTest() {
    guard let dir = SpriteLibrary.locate(), let lib = try? SpriteLibrary(assets: dir) else { print("그림 폴더를 찾지 못함"); exit(1) }
    var renders = 0, missing = 0
    let sc = SpriteController(library: lib)
    var logs: [String] = []
    sc.onLog = { logs.append($0); if ProcessInfo.processInfo.environment["NODI_DEBUG"] != nil { print(String(format: "%.3f", Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 1000)), $0) } }
    sc.render = { img, _, _ in renders += 1; if img == nil { missing += 1 } }
    let t0 = Date(); lib.preload(); print(String(format: "그림 준비 %.2f초", Date().timeIntervalSince(t0)))
    // 1) 14가지 시트·칸이 모두 읽히는지
    var bad: [String] = []
    for (n, a) in lib.cfg.animations { for f in a.frames + (a.outro ?? []) where lib.frame(a.sheet, f) == nil { bad.append("\(n)#\(f)") } }
    print("동작 \(lib.cfg.animations.count)개, 칸 읽기 실패: \(bad.isEmpty ? "없음" : bad.joined(separator: ","))")
    // 2) 연결 시험 6가지
    let runner = SequenceRunner(sc)
    var seqs = lib.cfg.testSequences
    func nextSeq() {
        guard !seqs.isEmpty else { print("그린 횟수 \(renders), 빈 그림 \(missing)"); exit(0) }
        let s = seqs.removeFirst()
        sc.testPlayReset(); logs.removeAll()
        runner.run(s.steps, speed: 1) {
            let order = logs.filter { $0.hasPrefix("재생:") || $0.hasPrefix("마무리:") || $0.hasPrefix("전환") || $0.hasPrefix("무시") || $0.hasPrefix("대기열") || $0.hasPrefix("끝") || $0.hasPrefix("유지") }
            print("\n[\(s.name)]\n  " + order.joined(separator: "\n  "))
            nextSeq()
        }
    }
    nextSeq()
    RunLoop.main.run()
}
extension SpriteController {
    /// 자체 시험 전용: 처음 상태(idle, 앉은 자세)로 되돌림
    func testPlayReset() { pose = "sit"; testPlay("idle") }
}
