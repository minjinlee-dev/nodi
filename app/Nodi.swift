// Nodi — Claude Code 허용 질문을 말풍선으로 보여 주는 작은 캐릭터 (macOS 전용, 1단계)
// 통신: 127.0.0.1 로컬만, 번호표 서명이 맞는 요청만 받는다. 사용자가 버튼을 누르기 전에는 어떤 것도 허용하지 않는다.
import Cocoa
import CryptoKit
import Network
import ServiceManagement

let serverPort: UInt16 = 47821
let askTimeout: TimeInterval = 115   // 훅(120초)보다 먼저 포기 → 원래 터미널 질문으로

// MARK: - 요청 한 건
final class Ask {
    let folder: String, tool: String, text: String
    var proof = ""                     // 요청의 서명. 답의 서명을 이 요청에만 묶는다
    var alwaysLabel: String? = nil
    var warning: String? = nil
    let deadline = Date().addingTimeInterval(askTimeout)
    let conn: NWConnection
    var finished = false
    var timer: DispatchWorkItem?
    init(folder: String, tool: String, text: String, conn: NWConnection) {
        self.folder = folder; self.tool = tool; self.text = text; self.conn = conn
    }
}

// MARK: - 캐릭터 (스프라이트 그림을 보여 주기만 함. 무엇을 보여 줄지는 SpriteController가 정함)
final class SpriteView: NSView {
    let imageLayer = CALayer()
    var displaySize: CGFloat = 192
    var onHover: ((Bool) -> Void)?
    var onClick: (() -> Void)?
    var onDragBegan: (() -> Void)?
    var onDragEnded: (() -> Void)?
    var onDragMove: ((CGFloat, CGFloat) -> Void)?    // 끄는 거리(dx, dy). 있으면 창 옮기기는 앱이 맡는다
    private var downMouse = NSPoint.zero, downOrigin = NSPoint.zero
    private var dragging = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        imageLayer.contentsGravity = .resizeAspect
        imageLayer.magnificationFilter = .linear
        imageLayer.minificationFilter = .trilinear
        layer?.addSublayer(imageLayer)
        layoutImage(.zero)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var mouseDownCanMoveWindow: Bool { false }   // 끌기는 직접 처리(클릭과 구분)

    func layoutImage(_ off: CGPoint) {   // 그림 칸 바닥이 항상 같은 자리(창 아래 가운데)에 오도록 고정
        let k = displaySize / 256
        CATransaction.begin(); CATransaction.setDisableActions(true)
        imageLayer.frame = CGRect(x: (bounds.width - displaySize) / 2 + off.x * k, y: off.y * k, width: displaySize, height: displaySize)
        CATransaction.commit()
    }
    override func layout() { super.layout(); layoutImage(.zero) }

    func show(_ img: CGImage?, offset: CGPoint, fade: Double) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if fade > 0 { let t = CATransition(); t.type = .fade; t.duration = fade; imageLayer.add(t, forKey: "fade") }
        imageLayer.contents = img
        CATransaction.commit()
        if offset != .zero { layoutImage(offset) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for a in trackingAreas { removeTrackingArea(a) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }
    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }

    override func mouseDown(with event: NSEvent) {
        downMouse = NSEvent.mouseLocation
        downOrigin = window?.frame.origin ?? .zero
        dragging = false
    }
    override func mouseDragged(with event: NSEvent) {
        let m = NSEvent.mouseLocation
        let dx = m.x - downMouse.x, dy = m.y - downMouse.y
        if !dragging {
            guard abs(dx) + abs(dy) > 4 else { return }
            dragging = true; onDragBegan?()
        }
        if let f = onDragMove { f(dx, dy) } else { window?.setFrameOrigin(NSPoint(x: downOrigin.x + dx, y: downOrigin.y + dy)) }
    }
    override func mouseUp(with event: NSEvent) {
        if dragging { dragging = false; onDragEnded?() } else { onClick?() }
    }
}

// 메모 입력 때만 키보드를 받는다(평소에는 터미널 입력을 가로채지 않는다)
final class NodiPanel: NSPanel {
    var allowKey = false
    override var canBecomeKey: Bool { allowKey }
}

// MARK: - 본체
final class Controller: NSObject, NSWindowDelegate {
    let idleSize = NSSize(width: 192, height: 192)
    let panel: NodiPanel
    let character: SpriteView
    var sprite: SpriteController?
    var runner: SequenceRunner?
    var settings: AppSettings?
    var testMode = false              // "동작 시험" 중에는 앱 상태가 그림을 바꾸지 않는다
    var dragStartAnchor = NSPoint.zero
    var dragging = false, sleeping = false, trackActive = false
    var lastGaze = "", lastNear = Date.distantPast
    var sleepTimer: Timer?, trackTimer: Timer?, ticker: Timer?, saveWork: DispatchWorkItem?
    var mouseMonitors: [Any] = []
    let bubble: BubbleView
    var asks: [Ask] = []
    var anchor = NSPoint.zero          // 창의 오른쪽 아래 모서리(말풍선이 열려도 캐릭터 자리는 그대로)
    var suppress = false
    var hover = false
    var toastText: String?
    var toastTimer: Timer?
    let toast = ToastView(frame: .zero)
    var viewIndex = 0                 // 여러 요청 중 지금 보고 있는 것
    var shown: Ask?
    var soundOn = true
    let soundItem = NSMenuItem(title: "Alert Sound", action: nil, keyEquivalent: "")
    var current: Ask? { asks.isEmpty ? nil : asks[min(viewIndex, asks.count - 1)] }
    var listener: NWListener?
    var secret: SymmetricKey?          // 켜질 때마다 새로 만드는 번호표. 없으면 아무 요청도 받지 않는다
    var serverError: String? = "starting"        // nil이면 요청을 받을 수 있음(메뉴에만 보이므로 영문)
    var hookReady = true
    let statusItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let loginItem = NSMenuItem(title: "Start at Login", action: nil, keyEquivalent: "")
    var devItems: [NSMenuItem] = []         // Option을 누른 채 메뉴를 열 때만 보임
    let foxItem = NSMenuItem(title: "Hide Nodi", action: nil, keyEquivalent: "")     // 숨긴 상태면 "Show Nodi"
    var barItem: NSStatusItem?              // 메뉴 막대 아이콘
    var foxHidden = false                   // "숨기기"를 누른 상태(요청이 있는 동안만 잠깐 나타남)
    lazy var manager = ConnectionManager()

    override init() {
        panel = NodiPanel(contentRect: NSRect(origin: .zero, size: idleSize),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        character = SpriteView(frame: NSRect(origin: .zero, size: idleSize))
        bubble = BubbleView(frame: NSRect(x: 0, y: 0, width: BubbleView.width, height: BubbleView.minHeight))
        super.init()
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.canHide = false          // 맥의 앱 가리기(Option+클릭, Cmd+H)에 숨지 않게
        panel.isMovableByWindowBackground = false   // 옮기기는 여우를 끌어서(말풍선 자리는 앱이 정함)
        panel.delegate = self
        panel.contentView = NSView()
        panel.contentView?.addSubview(bubble)
        toast.isHidden = true
        panel.contentView?.addSubview(toast)
        panel.contentView?.addSubview(character)
        bubble.isHidden = true
        bubble.allowButton.target = self; bubble.allowButton.action = #selector(allowTapped)
        bubble.denyButton.target = self; bubble.denyButton.action = #selector(denyTapped)
        bubble.alwaysButton.target = self; bubble.alwaysButton.action = #selector(alwaysTapped)
        bubble.memoButton.target = self; bubble.memoButton.action = #selector(memoToggle)
        bubble.memoSend.target = self; bubble.memoSend.action = #selector(memoSendTapped)
        bubble.memoField.target = self; bubble.memoField.action = #selector(memoSendTapped)
        bubble.prevButton.target = self; bubble.prevButton.action = #selector(prevTapped)
        bubble.nextButton.target = self; bubble.nextButton.action = #selector(nextTapped)

        let menu = NSMenu()
        menu.delegate = self
        let manage = NSMenuItem(title: "Manage Connections…", action: #selector(openManager), keyEquivalent: "")
        let reset = NSMenuItem(title: "Reset Position", action: #selector(resetPosition), keyEquivalent: "")
        let quit = NSMenuItem(title: "Quit Nodi", action: #selector(quitApp), keyEquivalent: "")
        manage.target = self; reset.target = self; quit.target = self
        loginItem.target = self; loginItem.action = #selector(toggleLogin)
        soundItem.target = self; soundItem.action = #selector(toggleSound)
        soundOn = loadSound()
        soundItem.state = soundOn ? .on : .off
        let testItem = NSMenuItem(title: "Motion Test", action: nil, keyEquivalent: "")
        foxItem.target = self; foxItem.action = #selector(toggleFox)
        devItems = [testItem, .separator()]
        for it in [statusItem, .separator(), foxItem, reset, .separator(), soundItem, loginItem, manage, .separator()] + devItems + [quit] { menu.addItem(it) }
        for it in devItems { it.isHidden = true }
        setupSprites(testItem: testItem)
        character.menu = menu
        setupBarItem(menu)          // 메뉴 막대 아이콘과 여우 오른쪽 클릭이 같은 메뉴
        foxHidden = readSettings()["foxHidden"] as? Bool ?? false
        hookReady = Connections.installHook()

        anchor = loadAnchor() ?? defaultAnchor()
        character.onHover = { [weak self] h in self?.hover = h; self?.updateAlpha() }
        applyWindow(asking: false)
        updateVisibility()
        updateAlpha()
        secret = Secret.create()
        startServer()
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(showFox), name: Controller.showNotice, object: nil)
        resetActivity()
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    // 위치 저장
    var positionFile: URL {
        let dir = NodiPaths.support
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("position.json")
    }
    var settingsFile: URL { positionFile.deletingLastPathComponent().appendingPathComponent("settings.json") }
    func readSettings() -> [String: Any] {
        guard let d = try? Data(contentsOf: settingsFile),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [:] }
        return o
    }
    func writeSetting(_ key: String, _ value: Any) {
        var o = readSettings(); o[key] = value
        if let d = try? JSONSerialization.data(withJSONObject: o) { try? d.write(to: settingsFile) }
    }
    func loadSound() -> Bool { (readSettings()["sound"] as? Bool) ?? true }
    @objc func toggleSound() {
        soundOn.toggle()
        soundItem.state = soundOn ? .on : .off
        writeSetting("sound", soundOn)
        if soundOn { NSSound(named: NSSound.Name("Tink"))?.play() }
    }
    @objc func prevTapped() { viewIndex = max(0, viewIndex - 1); refresh() }
    @objc func nextTapped() { viewIndex = min(asks.count - 1, viewIndex + 1); refresh() }
    func loadAnchor() -> NSPoint? {
        guard let d = try? Data(contentsOf: positionFile),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Double],
              let x = o["x"], let y = o["y"] else { return nil }
        let p = NSPoint(x: x, y: y)
        // 화면 밖이면 버린다
        let box = NSRect(x: p.x - idleSize.width, y: p.y, width: idleSize.width, height: idleSize.height)
        return NSScreen.screens.contains { $0.frame.intersects(box) } ? p : nil
    }
    func saveAnchor() {
        let o = ["x": Double(anchor.x), "y": Double(anchor.y)]
        if let d = try? JSONSerialization.data(withJSONObject: o) { try? d.write(to: positionFile) }
    }
    func defaultAnchor() -> NSPoint {
        let v = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        return NSPoint(x: v.maxX - 24, y: v.minY + 24)
    }
    @objc func screensChanged() {       // 모니터가 바뀌면 자리를 다시 잡는다
        let box = NSRect(x: anchor.x - idleSize.width, y: anchor.y, width: idleSize.width, height: idleSize.height)
        if !NSScreen.screens.contains(where: { $0.frame.intersects(box) }) { anchor = defaultAnchor() }
        applyWindow(asking: !asks.isEmpty)
    }
    func windowDidMove(_ notification: Notification) {
        guard !suppress else { return }
        anchor = NSPoint(x: panel.frame.minX + character.frame.maxX, y: panel.frame.minY + character.frame.minY)
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.saveAnchor() }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
    }
    @objc func resetPosition() {
        anchor = defaultAnchor(); saveAnchor(); applyWindow(asking: !asks.isEmpty)
    }
    @objc func quitApp() {
        for a in asks { a.conn.cancel() }
        NSApp.terminate(nil)
    }

    // 창 크기/배치: 캐릭터 자리는 그대로, 말풍선은 화면 여유가 있는 쪽으로 연다
    func applyWindow(asking: Bool) { applyWindow(mode: asking ? 2 : (toastText != nil ? 1 : 0)) }
    // mode 0 = 쉬는 중, 1 = 작업 끝 알림, 2 = 허용 질문
    func applyWindow(mode: Int) {
        let fox = NSRect(x: anchor.x - idleSize.width, y: anchor.y, width: idleSize.width, height: idleSize.height)   // 화면 좌표
        var f = fox
        var place: Placement?
        if mode != 0 {
            let center = NSPoint(x: fox.midX, y: fox.midY)
            let screen = NSScreen.screens.first { $0.frame.contains(center) } ?? NSScreen.screens.first { $0.frame.intersects(fox) } ?? NSScreen.screens[0]
            let size = mode == 2 ? NSSize(width: BubbleView.width, height: bubble.fittingHeight()) : NSSize(width: toast.fittingWidth, height: ToastView.height)
            let p = BubblePlacer.place(fox: fox, size: size, screen: screen.visibleFrame)
            place = p
            f = p.frame.union(fox)
        }
        // 창과 내용을 한 번에 바꿔 깜빡이지 않게 한다
        suppress = true
        panel.setFrame(f, display: false)
        suppress = false
        character.frame = fox.offsetBy(dx: -f.minX, dy: -f.minY)
        bubble.isHidden = mode != 2
        toast.isHidden = mode != 1
        if let p = place {
            let r = p.frame.offsetBy(dx: -f.minX, dy: -f.minY)
            if mode == 2 { bubble.frame = r; bubble.edge = p.edge; bubble.tipX = p.tipX; bubble.relayout() }
            else { toast.frame = r; toast.edge = p.edge; toast.tipX = p.tipX }
        }
        panel.display()
    }

    func refresh() {
        guard let a = current else {
            shown = nil
            applyWindow(asking: false)
            updateTicker(); updateBase()
            updateVisibility()          // 숨기기 상태였으면 답한 뒤 다시 숨는다
            return
        }
        viewIndex = min(viewIndex, asks.count - 1)
        if toastText != nil { toastText = nil; toastTimer?.invalidate() }
        if shown !== a {          // 보는 요청이 바뀐 때만 내용·메모칸을 새로 채운다(쓰던 메모 보호)
            shown = a
            endMemo()
            bubble.hasAlways = a.alwaysLabel != nil
            bubble.alwaysText = L("Always allow  ·  %@", a.alwaysLabel ?? "")
            bubble.warn = a.warning != nil
            bubble.header.stringValue = (a.warning != nil ? "⚠  " : "") + "\(a.folder)  ·  \(a.tool)"
            bubble.header.toolTip = bubble.header.stringValue
            bubble.warnLabel.stringValue = a.warning.map { "⚠ \($0)" } ?? ""
            bubble.warnLabel.toolTip = a.warning
            bubble.textView.string = a.text
            bubble.textView.scrollToBeginningOfDocument(nil)
        }
        let n = asks.count
        updateInfo()
        bubble.prevButton.isHidden = n <= 1
        bubble.nextButton.isHidden = n <= 1
        bubble.counter.isHidden = n <= 1
        applyWindow(asking: true)
        updateTicker(); updateBase()
        bubble.needsDisplay = true
        updateVisibility()              // 요청이 있으면 숨기기 상태라도 반드시 보인다
        updateAlpha()
    }

    func updateInfo() {
        guard let a = current else { return }
        let left = max(0, Int(a.deadline.timeIntervalSinceNow))
        bubble.info.stringValue = L("%d:%02d left", left / 60, left % 60)
        bubble.counter.stringValue = "\(viewIndex + 1) / \(asks.count)"
    }

    func updateAlpha() {   // 쉬는 중에는 흐리게, 마우스를 올리면 또렷하게
        panel.alphaValue = (asks.isEmpty && toastText == nil && !hover) ? 0.45 : 1
    }

    func showDone(_ folder: String) {
        guard asks.isEmpty else { return }
        if foxHidden {                  // 숨긴 동안에는 끝남 표시를 띄우지 않는다(소리는 설정대로)
            if soundOn { NSSound(named: NSSound.Name("Glass"))?.play() }
            return
        }
        toastText = L("✓ %@ done", folder)
        toast.text = toastText ?? ""
        resetActivity()
        sprite?.playOnce("complete")
        if soundOn { NSSound(named: NSSound.Name("Glass"))?.play() }
        toastTimer?.invalidate()
        toastTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { [weak self] _ in
            guard let s = self else { return }
            s.toastText = nil
            s.applyWindow(asking: !s.asks.isEmpty); s.updateAlpha()
        }
        applyWindow(asking: false)
        panel.orderFrontRegardless()
        updateAlpha()
    }

    @objc func allowTapped() { if let a = current { finish(a, "allow") } }
    @objc func denyTapped() { if let a = current { finish(a, "deny") } }
    @objc func alwaysTapped() { if let a = current, a.alwaysLabel != nil { finish(a, "always") } }
    @objc func memoToggle() {
        if bubble.memoMode { endMemo(); return }
        bubble.memoMode = true
        panel.allowKey = true
        panel.makeKey()
        panel.makeFirstResponder(bubble.memoField)
    }
    @objc func memoSendTapped() {
        guard let a = current else { return }
        let m = bubble.memoField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        finish(a, "deny", message: m)
    }
    func endMemo() {
        bubble.memoMode = false
        bubble.memoField.stringValue = ""
        panel.allowKey = false
        if panel.isKeyWindow { panel.resignKey() }
    }

    func finish(_ a: Ask, _ decision: String, message: String = "") {
        guard !a.finished else { return }
        a.finished = true; a.timer?.cancel()
        asks.removeAll { $0 === a }
        resetActivity()
        if decision == "allow" || decision == "always" { sprite?.playOnce("approve") }
        else if decision != "none" { sprite?.playOnce("reject") }
        var obj: [String: Any] = ["decision": decision, "message": message]
        if let key = secret { obj["proof"] = Secret.sign(key, ["reply", a.proof, decision, message].map { Data($0.utf8) }) }
        let body = String(decoding: (try? JSONSerialization.data(withJSONObject: obj)) ?? Data("{\"decision\":\"none\"}".utf8), as: UTF8.self)
        let resp = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
        a.conn.send(content: resp.data(using: .utf8), completion: .contentProcessed { _ in a.conn.cancel() })
        refresh()
    }
    func dropWithoutAnswer(_ a: Ask) {      // 훅이 먼저 끊었거나 시간 초과: 결정 없음
        guard !a.finished else { return }
        finish(a, "none")
    }

    // MARK: 로컬 서버 (127.0.0.1)
    func startServer() {
        let params = NWParameters.tcp
        guard let port = NWEndpoint.Port(rawValue: serverPort) else { return }
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: port)   // 이 컴퓨터 안에서만
        do {
            let l = try NWListener(using: params)
            l.stateUpdateHandler = { [weak self, weak l] state in
                switch state {
                case .ready: self?.serverError = nil
                case .failed(let e), .waiting(let e):
                    l?.cancel()
                    self?.serverFailed(e)
                default: break
                }
            }
            l.newConnectionHandler = { [weak self] c in self?.receive(c) }
            l.start(queue: .main)
            listener = l
        } catch { serverFailed(error) }
    }

    // 꺼지지 않고 상태 줄에 이유를 보이며 5초 뒤 다시 시도한다(그동안 요청은 원래 터미널 질문으로)
    func serverFailed(_ error: Error) {
        if case NWError.posix(.EADDRINUSE) = error { serverError = "another program is using port \(serverPort)" }
        else { serverError = "couldn't open the local port" }
        fputs("Nodi: 서버 오류 \(error)\n", stderr)
        listener = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            if self?.listener == nil { self?.startServer() }
        }
    }

    func receive(_ c: NWConnection) {
        c.start(queue: .main)
        var buf = Data()
        func more() {
            c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, complete, err in
                if let d = data { buf.append(d) }
                if err != nil { c.cancel(); return }
                if let r = Controller.parseBody(buf) {
                    // 서명이 없거나 틀리면 답 없이 끊는다 → 훅은 결정 없음 → 원래 터미널 질문
                    let done = r.path == "/done"
                    guard let s = self, let key = s.secret, !r.nonce.isEmpty,
                          Secret.verify(key, proof: r.proof, [Data((done ? "done" : "ask").utf8), Data(r.nonce.utf8), r.body]) else { c.cancel(); return }
                    if done { s.handleDone(r.body, c) } else { s.enqueue(r.body, c, proof: r.proof) }
                    return
                }
                if complete || buf.count > 64 << 20 { c.cancel(); return }
                more()
            }
        }
        more()
    }

    static func parseBody(_ d: Data) -> (path: String, body: Data, nonce: String, proof: String)? {
        let sep = Data("\r\n\r\n".utf8)
        guard let r = d.range(of: sep) else { return nil }
        let rawHead = String(decoding: d[d.startIndex..<r.lowerBound], as: UTF8.self)
        let parts = rawHead.split(separator: "\r\n", maxSplits: 1, omittingEmptySubsequences: true).first?.split(separator: " ") ?? []
        let path = parts.count > 1 ? String(parts[1]) : "/ask"
        let head = rawHead.lowercased()
        func header(_ name: String) -> String {
            let line = head.split(separator: "\r\n").last { $0.hasPrefix(name + ":") }
            return line.map { $0.dropFirst(name.count + 1).trimmingCharacters(in: .whitespaces) } ?? ""
        }
        let len = max(0, Int(header("content-length")) ?? 0)
        let body = d[r.upperBound...]
        return body.count >= len ? (path, Data(body.prefix(len)), header("x-nodi-nonce"), header("x-nodi-proof")) : nil
    }

    func handleDone(_ body: Data, _ c: NWConnection) {
        let o = (try? JSONSerialization.jsonObject(with: body) as? [String: Any]) ?? [:]
        let cwd = (o["cwd"] as? String) ?? ""
        let resp = "HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}"
        c.send(content: resp.data(using: .utf8), completion: .contentProcessed { _ in c.cancel() })
        showDone(cwd.isEmpty ? L("task") : (cwd as NSString).lastPathComponent)
    }

    func enqueue(_ body: Data, _ c: NWConnection, proof: String) {
        guard let o = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { c.cancel(); return }
        let cwd = (o["cwd"] as? String) ?? ""
        let folder = cwd.isEmpty ? L("(unknown)") : (cwd as NSString).lastPathComponent
        let tool = (o["tool"] as? String) ?? L("(unknown tool)")
        let a = Ask(folder: folder, tool: tool, text: Controller.format(o["input"]), conn: c)
        a.proof = proof
        a.warning = Controller.danger(o["input"])
        if let sg = o["suggestions"] as? [[String: Any]], !sg.isEmpty { a.alwaysLabel = Controller.summarize(sg) }
        let t = DispatchWorkItem { [weak self, weak a] in if let a = a { self?.dropWithoutAnswer(a) } }
        a.timer = t
        DispatchQueue.main.asyncAfter(deadline: .now() + askTimeout, execute: t)
        // 훅이 연결을 끊으면(터미널에서 먼저 답함 등) 말풍선을 거둔다
        c.receive(minimumIncompleteLength: 1, maximumLength: 1) { [weak self, weak a] _, _, complete, err in
            if let a = a, complete || err != nil { self?.dropWithoutAnswer(a) }
        }
        asks.append(a)
        endTest()
        resetActivity()
        if soundOn { NSSound(named: NSSound.Name("Tink"))?.play() }
        refresh()
    }

    // 위험해 보이는 것을 알려 준다(알림일 뿐, 자동으로 막거나 허용하지 않는다)
    static func danger(_ input: Any?) -> String? {
        guard let d = input as? [String: Any] else { return nil }
        var hits: [String] = []
        if let c = d["command"] as? String {
            let pats: [(String, String)] = [
                ("rm", "\\brm\\b"), ("sudo", "\\bsudo\\b"), ("chmod/chown", "\\b(chmod|chown)\\b"),
                ("dd/mkfs", "\\b(dd|mkfs)\\b"), ("git push", "\\bgit\\s+push\\b"),
                ("git reset --hard", "reset\\s+--hard"), ("git clean", "\\bgit\\s+clean\\b"),
                (L("runs a download"), "(curl|wget)[^|\\n]*\\|\\s*(sudo\\s+)?(ba|z)?sh"),
                ("launchctl/defaults", "\\b(launchctl|defaults\\s+write)\\b"), ("kill", "\\b(kill|pkill|killall)\\b")]
            for (n, p) in pats where c.range(of: p, options: .regularExpression) != nil { hits.append(n) }
        }
        let sensitive = [".env", "/.ssh/", "/etc/", "settings.json", "LaunchAgents", "/.claude/", "id_rsa", "credentials"]
        for k in ["file_path", "path"] {
            if let p = d[k] as? String, sensitive.contains(where: { p.contains($0) }) { hits.append(L("sensitive path")); break }
        }
        return hits.isEmpty ? nil : hits.joined(separator: ", ")
    }

    // "항상 허용"을 누르면 무엇이 열리는지 한 줄로
    static func summarize(_ sg: [[String: Any]]) -> String {
        let dest = ["session": L("this session"), "localSettings": L("this folder (private)"), "projectSettings": L("project settings"), "userSettings": L("all my sessions")]
        return sg.map { s -> String in
            var what = (s["type"] as? String) ?? "?"
            if let rules = s["rules"] as? [[String: Any]] {
                what = rules.map { r -> String in
                    let t = (r["toolName"] as? String) ?? "?"
                    if let c = r["ruleContent"] as? String, !c.isEmpty { return "\(t)(\(c))" }
                    return t
                }.joined(separator: ", ")
            } else if let m = s["mode"] as? String { what = L("mode %@", m) }
            let d = (s["destination"] as? String).map { dest[$0] ?? $0 } ?? ""
            return d.isEmpty ? what : "\(what) → \(d)"
        }.joined(separator: " / ")
    }

    // 도구 입력 전체를 잘라내지 않고 보여 준다
    static func format(_ input: Any?) -> String {
        guard let dict = input as? [String: Any] else { return pretty(input) }
        let first = ["command", "file_path", "path", "url", "pattern", "description"]
        let keys = first.filter { dict[$0] != nil } + dict.keys.filter { !first.contains($0) }.sorted()
        return keys.map { k -> String in
            let v = dict[k]!
            if let s = v as? String { return "[\(k)]\n\(s)" }
            return "[\(k)]\n\(pretty(v))"
        }.joined(separator: "\n\n")
    }
    static func pretty(_ v: Any?) -> String {
        guard let v = v, JSONSerialization.isValidJSONObject(v),
              let d = try? JSONSerialization.data(withJSONObject: v, options: [.prettyPrinted, .sortedKeys]) else { return v.map { "\($0)" } ?? "" }
        return String(decoding: d, as: UTF8.self)
    }
}



// MARK: - 메뉴: 연결 상태, 연결 관리, 자동 시작
// 메뉴 글자는 시스템 언어와 상관없이 항상 영문(말풍선·창·안내 문구는 L()로 시스템 언어)
extension Controller: NSMenuDelegate {
    var statusText: String {
        if let r = serverError { return "○ Not receiving (\(r))" }
        if !hookReady { return "○ Not receiving (couldn't create the connection file)" }
        if secret == nil { return "○ Not receiving (couldn't create the secret file)" }
        let global = Connections.globalOn ? " · all sessions" : ""
        return "● Ready · \(Connections.connectedCount) connected\(global) · \(asks.count) waiting"
    }

    func menuNeedsUpdate(_ menu: NSMenu) { refreshMenu(option: NSEvent.modifierFlags.contains(.option)) }
    func refreshMenu(option: Bool) {
        statusItem.title = statusText
        statusItem.isEnabled = false
        foxItem.title = foxHidden ? "Show Nodi" : "Hide Nodi"
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        for it in devItems { it.isHidden = !option }
    }

    @objc func openManager() { manager.show() }

    @objc func toggleLogin() {
        let service = SMAppService.mainApp
        var problem: String?
        if Bundle.main.bundleURL.pathExtension != "app" {
            problem = L("Only available when started from Nodi.app.")
        } else {
            do {
                if service.status == .enabled { try service.unregister() } else { try service.register() }
                if service.status == .requiresApproval { problem = L("Allow Nodi in System Settings > General > Login Items.") }
            } catch { problem = L("Couldn't change: %@", error.localizedDescription) }
        }
        if let p = problem {
            NSApp.activate(ignoringOtherApps: true)
            let a = NSAlert(); a.messageText = L("Start at Login"); a.informativeText = p; a.runModal()
        }
    }
}

// MARK: - 메뉴 막대 아이콘, 여우 숨기기/보이기
extension Controller {
    static let showNotice = Notification.Name("app.nodi.Nodi.show")     // 두 번째 실행이 보내는 "여우 보여 줘"

    func setupBarItem(_ menu: NSMenu) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let icon = Controller.barIcon() { item.button?.image = icon }
        else { item.button?.title = "Nodi" }        // 그림이 없어도 메뉴는 남긴다
        item.button?.setAccessibilityLabel("Nodi")
        item.menu = menu
        barItem = item
    }
    // 검정 한 장(18·36px)을 템플릿으로: 라이트·다크에 맞는 색은 macOS가 정한다
    static func barIcon() -> NSImage? {
        guard let dir = SpriteLibrary.locate()?.appendingPathComponent("menubar") else { return nil }
        let image = NSImage(size: NSSize(width: 18, height: 18))
        for name in ["menubar_icon.png", "menubar_icon@2x.png"] {
            guard let rep = NSImageRep(contentsOf: dir.appendingPathComponent(name)) else { continue }
            rep.size = image.size
            image.addRepresentation(rep)
        }
        guard !image.representations.isEmpty else { return nil }
        image.isTemplate = true
        return image
    }

    // 보여야 하는 때: 숨기기를 누르지 않았거나, 답을 기다리는 요청이 있을 때
    func updateVisibility() {
        if !foxHidden || !asks.isEmpty { panel.orderFrontRegardless() }
        else { panel.orderOut(nil) }
    }
    func setFoxHidden(_ hidden: Bool) {
        foxHidden = hidden
        writeSetting("foxHidden", hidden)
        if hidden && asks.isEmpty { toastText = nil; toastTimer?.invalidate(); applyWindow(asking: false) }
        updateVisibility()
    }
    @objc func toggleFox() { if foxHidden { showFox() } else { setFoxHidden(true) } }
    @objc func showFox() {
        // 화면 밖으로 나가 절반도 안 보이면 처음 위치로
        let box = NSRect(x: anchor.x - idleSize.width, y: anchor.y, width: idleSize.width, height: idleSize.height)
        let seen = NSScreen.screens.map { s -> CGFloat in let r = s.frame.intersection(box); return r.width * r.height }.max() ?? 0
        if seen < box.width * box.height / 2 { anchor = defaultAnchor(); saveAnchor(); applyWindow(asking: !asks.isEmpty) }
        setFoxHidden(false)
    }
}

// Nodi.app을 다시 더블클릭하면 새로 켜지지 않고 이 호출이 온다
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var controller: Controller?
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        controller?.showFox()
        return false
    }
}

// MARK: - 스프라이트 연결 (앱 상태 → 동작)
extension Controller {
    func setupSprites(testItem: NSMenuItem) {
        guard let dir = SpriteLibrary.locate(), let lib = try? SpriteLibrary(assets: dir) else {
            fputs("Nodi: 그림 폴더(Nodi_Assets)를 찾지 못했습니다. README의 '그림 위치'를 확인하세요.\n", stderr); exit(1)
        }
        lib.preload()
        let sc = SpriteController(library: lib)
        character.displaySize = CGFloat(lib.cfg.displaySize)
        sc.render = { [weak self] img, off, fade in self?.character.show(img, offset: off, fade: fade) }
        sprite = sc
        settings = lib.cfg.app
        runner = SequenceRunner(sc)
        sc.setBase("idle")

        // 마우스 따라보기: 움직임 이벤트만 받는다(권한 불필요, 움직임이 없으면 일 안 함)
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: { [weak self] _ in self?.mouseMoved() }) { mouseMonitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved, handler: { [weak self] e in self?.mouseMoved(); return e }) { mouseMonitors.append(m) }
        character.onClick = { [weak self] in self?.resetActivity(); self?.sprite?.playOnce("click") }
        character.onDragMove = { [weak self] dx, dy in self?.dragMoved(dx, dy) }
        character.onDragBegan = { [weak self] in self?.dragStartAnchor = self?.anchor ?? .zero; self?.dragging = true; self?.resetActivity(); self?.updateBase() }
        character.onDragEnded = { [weak self] in self?.dragging = false; self?.updateBase() }
        bubble.onMemoChange = { [weak self] in self?.updateBase() }

        // 오른쪽 클릭 > 동작 시험
        let sub = NSMenu()
        for n in lib.cfg.order {
            let en = lib.cfg.animations[n]?.label.components(separatedBy: " (").first ?? n   // 설정의 이름은 "Idle (쉬는 중)" 꼴 → 영문만
            let it = NSMenuItem(title: en, action: #selector(testState(_:)), keyEquivalent: "")
            it.target = self; it.representedObject = n; sub.addItem(it)
        }
        sub.addItem(.separator())
        for (i, t) in lib.cfg.testSequences.enumerated() {
            let it = NSMenuItem(title: "Chain: \(EN(t.name))", action: #selector(testChain(_:)), keyEquivalent: "")
            it.target = self; it.tag = i; sub.addItem(it)
        }
        sub.addItem(.separator())
        let end = NSMenuItem(title: "End Test", action: #selector(testEnd), keyEquivalent: "")
        end.target = self; sub.addItem(end)
        testItem.submenu = sub
    }

    // 끄는 동안 캐릭터 자리(anchor)를 옮기고, 말풍선도 그 자리에 맞춰 위·아래/왼·오른쪽을 다시 고른다
    func dragMoved(_ dx: CGFloat, _ dy: CGFloat) {
        anchor = NSPoint(x: dragStartAnchor.x + dx, y: dragStartAnchor.y + dy)
        applyWindow(mode: asks.isEmpty ? (toastText != nil ? 1 : 0) : 2)
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.saveAnchor() }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
    }

    @objc func testState(_ s: NSMenuItem) {
        guard let n = s.representedObject as? String else { return }
        runner?.cancel(); sprite?.speed = 1; testMode = true
        sprite?.testPlay(n)
    }
    @objc func testChain(_ s: NSMenuItem) {
        guard let c = sprite?.cfg.testSequences[s.tag] else { return }
        testMode = true
        sprite?.testPlayReset()
        runner?.run(c.steps) { [weak self] in self?.endTest() }
    }
    @objc func testEnd() { endTest() }
    func endTest() {
        guard testMode else { return }
        testMode = false; runner?.cancel(); sprite?.speed = 1
        updateBase()
    }

    // 지금 앱 상황에 맞는 "기본 동작"을 정한다. 위험 > 끌기 > 질문류 > 잠 > 따라보기 > 쉬기
    func updateBase() {
        guard let sc = sprite, let st = settings, !testMode else { return }
        var name = "idle"
        if asks.contains(where: { $0.warning != nil }) { name = "danger" }
        else if dragging { name = "dragged" }
        else if !asks.isEmpty {
            let left = asks.map { $0.deadline.timeIntervalSinceNow }.min() ?? 999
            if bubble.memoMode { name = "memo" }
            else if left <= st.hurrySeconds { name = "hurry" }
            else if asks.count >= st.anxiousCount { name = "anxious" }
            else { name = "question" }
        }
        else if sleeping { name = "sleep" }
        else if trackActive { name = "tracking" }
        sc.setBase(name)
    }

    // 활동이 있으면 잠 타이머를 새로 건다(타이머는 하나, 한 번만 울림)
    func resetActivity() {
        sleepTimer?.invalidate(); sleepTimer = nil
        if sleeping { sleeping = false; updateBase() }
        guard let st = settings, asks.isEmpty else { return }
        sleepTimer = Timer.scheduledTimer(withTimeInterval: st.sleepAfterMinutes * 60, repeats: false) { [weak self] _ in
            guard let s = self, s.asks.isEmpty else { return }
            s.sleeping = true; s.updateBase()
        }
    }

    // 질문이 있는 동안만 1초 시계(남은 시간·서두름·다시 알림). 없으면 멈춘다.
    func updateTicker() {
        if asks.isEmpty { ticker?.invalidate(); ticker = nil; return }
        guard ticker == nil else { return }
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            guard let s = self else { return }
            s.updateInfo(); s.updateBase()
            if let sc = s.sprite, let st = s.settings, sc.isHolding, let since = sc.holdingSince,
               Date().timeIntervalSince(since) >= st.questionNudgeSeconds { sc.restartBase() }
        }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    func mouseMoved() {
        guard let st = settings, let sc = sprite else { return }
        let m = NSEvent.mouseLocation
        let f = panel.frame
        let c = NSPoint(x: f.minX + character.frame.midX, y: f.minY + character.frame.midY)
        let dx = m.x - c.x, dy = m.y - c.y
        guard (dx * dx + dy * dy).squareRoot() <= st.trackRadius else { return }
        let g: String                  // 눈 높이는 칸 가운데보다 조금 아래
        let ey = dy + 16
        if abs(dx) < 50 && abs(ey) < 60 { g = "center" }
        else if abs(ey) > abs(dx) { g = ey > 0 ? "up" : "down" }
        else { g = dx < 0 ? "left" : "right" }
        if g != lastGaze { lastGaze = g; sc.setGaze(g) }
        guard asks.isEmpty, !testMode else { return }
        lastNear = Date()
        if !trackActive {
            trackActive = true; resetActivity(); updateBase(); sc.setGaze(g)
            scheduleTrackRelease(st.trackReleaseMs)
        }
    }
    func scheduleTrackRelease(_ ms: Int) {
        trackTimer?.invalidate()
        trackTimer = Timer.scheduledTimer(withTimeInterval: Double(ms) / 1000, repeats: false) { [weak self] _ in
            guard let s = self, let st = s.settings else { return }
            let rest = Double(st.trackReleaseMs) / 1000 - Date().timeIntervalSince(s.lastNear)
            if rest > 0.05 { s.scheduleTrackRelease(Int(rest * 1000) + 10); return }
            s.trackActive = false; s.updateBase()
        }
    }
}
