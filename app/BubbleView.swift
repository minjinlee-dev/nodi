// 말풍선 화면. 너비 320 고정, 높이는 내용에 맞춰 200~420. 색상표대로 코드로 그리고,
// Nodi_Assets/bubble_v2/ 에 정해진 이름의 PNG가 있으면 그 부분만 그림으로 바꾼다.
import Cocoa
import ImageIO

// MARK: - 색상표
enum Palette {
    static func hex(_ v: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }
    static let panel = hex(0xFFF8E9), field = hex(0xF2E7D3), line = hex(0x75452E), text = hex(0x493326)
    static let deny = hex(0xE97870), memo = hex(0xB8B2AA), allow = hex(0x79BD83), always = hex(0x39875A), danger = hex(0xE5484D)
}

// MARK: - 그림 부품
/// 투명한 가장자리를 잘라낸 그림
func trimmedImage(_ img: CGImage) -> CGImage {
    let w = img.width, h = img.height
    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = ctx.data else { return img }
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    let px = data.bindMemory(to: UInt8.self, capacity: w * h * 4)
    var x0 = w, x1 = -1, y0 = h, y1 = -1
    for y in 0..<h { for x in 0..<w where px[(y * w + x) * 4 + 3] > 12 {
        if x < x0 { x0 = x }; if x > x1 { x1 = x }; if y < y0 { y0 = y }; if y > y1 { y1 = y }
    } }
    guard x1 >= x0, y1 >= y0 else { return img }
    return img.cropping(to: CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)) ?? img
}

struct BubbleArt {
    private struct Size: Decodable { var w: CGFloat, h: CGFloat; var overlap: CGFloat? = nil }
    private struct Config: Decodable { var scale: CGFloat, corners: [String: CGFloat], tail: Size, tag: Size, dots: Size }
    static let names = ["bubble_board", "bubble_board_danger", "bubble_tail", "bubble_tail_danger", "cmd_box", "cmd_tag", "cmd_dots",
                        "btn_deny", "btn_memo", "btn_allow", "btn_always", "btn_prev", "btn_next"]
    private(set) var images: [String: CGImage] = [:]
    private var cfg = Config(scale: 2, corners: [:], tail: Size(w: 30, h: 20, overlap: 3), tag: Size(w: 36, h: 20), dots: Size(w: 36, h: 12))

    static var shared = BubbleArt(root: SpriteLibrary.locate())

    init(root: URL?) {
        guard let root = root else { return }
        if let d = try? Data(contentsOf: root.appendingPathComponent("config/bubble_v2.json")),
           let c = try? JSONDecoder().decode(Config.self, from: d), c.scale > 0 { cfg = c }
        for n in BubbleArt.names {
            let url = root.appendingPathComponent("bubble_v2/\(n).png")
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { continue }
            images[n] = trimmedImage(img)
        }
    }

    var tailWidth: CGFloat { cfg.tail.w }
    var tailOverlap: CGFloat { cfg.tail.overlap ?? 3 }
    var tailHeight: CGFloat { cfg.tail.h - tailOverlap }        // 말풍선 판 밖으로 나오는 길이
    var tagSize: NSSize { NSSize(width: cfg.tag.w, height: cfg.tag.h) }
    var dotsSize: NSSize { NSSize(width: cfg.dots.w, height: cfg.dots.h) }

    /// 9칸 늘리기: 모서리는 같은 비율로, 변과 가운데만 늘어난다. 그림이 없으면 false
    func nine(_ name: String, in r: NSRect) -> Bool {
        guard let img = images[name], let ctx = NSGraphicsContext.current?.cgContext, r.width > 0, r.height > 0 else { return false }
        let W = CGFloat(img.width), H = CGFloat(img.height)
        let c = cfg.corners[name] ?? 0
        let cw = max(0, min(c, W / 2 - 1)), ch = max(0, min(c, H / 2 - 1))
        var k = 1 / cfg.scale
        if cw > 0 { k = min(k, r.width / 2 / cw) }
        if ch > 0 { k = min(k, r.height / 2 / ch) }
        let sx: [CGFloat] = [0, cw, W - cw, W], sy: [CGFloat] = [0, ch, H - ch, H]          // 원본(위가 0)
        let dx: [CGFloat] = [r.minX, r.minX + cw * k, r.maxX - cw * k, r.maxX]
        let dy: [CGFloat] = [r.maxY, r.maxY - ch * k, r.minY + ch * k, r.minY]              // 화면(위에서 아래)
        ctx.saveGState(); ctx.interpolationQuality = .high
        for j in 0..<3 { for i in 0..<3 {
            let src = CGRect(x: sx[i], y: sy[j], width: sx[i + 1] - sx[i], height: sy[j + 1] - sy[j])
            let dst = CGRect(x: dx[i], y: dy[j + 1], width: dx[i + 1] - dx[i], height: dy[j] - dy[j + 1])
            if src.width > 0, src.height > 0, dst.width > 0, dst.height > 0, let p = img.cropping(to: src) { ctx.draw(p, in: dst) }
        } }
        ctx.restoreGState()
        return true
    }
    /// 늘리지 않는 그림(꼬리·장식·◀▶). 뒤집기 가능
    func whole(_ name: String, in r: NSRect, flipX: Bool = false, flipY: Bool = false) -> Bool {
        guard let img = images[name], let ctx = NSGraphicsContext.current?.cgContext else { return false }
        ctx.saveGState(); ctx.interpolationQuality = .high
        ctx.translateBy(x: r.midX, y: r.midY); ctx.scaleBy(x: flipX ? -1 : 1, y: flipY ? -1 : 1)
        ctx.draw(img, in: CGRect(x: -r.width / 2, y: -r.height / 2, width: r.width, height: r.height))
        ctx.restoreGState()
        return true
    }
}

// MARK: - 자리 잡기
enum TailEdge { case bottom, top, none }      // 꼬리가 나오는 변

struct Placement { var frame: NSRect, edge: TailEdge, tipX: CGFloat }

enum BubblePlacer {
    static let tipInset: CGFloat = 44         // 꼬리 끝이 말풍선 옆 가장자리에서 떨어진 거리

    /// fox: 캐릭터 칸(192×192), screen: 여우가 있는 화면의 쓸 수 있는 영역. 모두 화면 좌표.
    /// 기본 왼쪽 위 → 왼쪽이 좁으면 오른쪽 → 위가 좁으면 아래. 화면 밖으로 안 나가고 여우를 가리지 않는다.
    static func place(fox: NSRect, size: NSSize, screen v: NSRect) -> Placement {
        let earLeft = fox.minX + 51, earRight = fox.minX + 118       // 앉은 여우 그림의 귀 끝(꼬리털 때문에 몸이 왼쪽에 있음)
        let earY = fox.minY + 156, below = fox.minY + 2
        func clampX(_ x: CGFloat) -> CGFloat { max(v.minX, min(x, v.maxX - size.width)) }
        func clampY(_ y: CGFloat) -> CGFloat { max(v.minY, min(y, v.maxY - size.height)) }
        let toLeft = earLeft - (size.width - tipInset) >= v.minX
        let tip = toLeft ? earLeft : earRight
        let x = clampX(toLeft ? tip - (size.width - tipInset) : tip - tipInset)
        let tipX = max(24, min(tip - x, size.width - 24))
        if max(earY, v.minY) + size.height <= v.maxY {
            return Placement(frame: NSRect(x: x, y: max(earY, v.minY), width: size.width, height: size.height), edge: .bottom, tipX: tipX)
        }
        if min(below, v.maxY) - size.height >= v.minY {
            return Placement(frame: NSRect(x: x, y: min(below, v.maxY) - size.height, width: size.width, height: size.height), edge: .top, tipX: tipX)
        }
        // 위아래 모두 좁은 낮은 화면: 여우 옆에 둔다(꼬리 없음)
        var side = fox.minX + fox.width * 0.15 - size.width
        if side < v.minX { side = fox.maxX - fox.width * 0.15 }
        return Placement(frame: NSRect(x: clampX(side), y: clampY(fox.midY - size.height / 2), width: size.width, height: size.height), edge: .none, tipX: size.width / 2)
    }
}

/// 판 + 꼬리. 판이 차지한 자리를 돌려준다
@discardableResult
func drawPanel(_ bounds: NSRect, edge: TailEdge, tipX: CGFloat, warn: Bool, radius: CGFloat = 18) -> NSRect {
    let art = BubbleArt.shared, th = art.tailHeight
    var body = bounds
    body.size.height -= th
    if edge != .top { body.origin.y += th }
    let stroke = warn ? Palette.danger : Palette.line
    let width: CGFloat = warn ? 3 : 2
    if !art.nine(warn ? "bubble_board_danger" : "bubble_board", in: body) {
        let p = NSBezierPath(roundedRect: body.insetBy(dx: width / 2, dy: width / 2), xRadius: radius, yRadius: radius)
        Palette.panel.setFill(); p.fill()
        stroke.setStroke(); p.lineWidth = width; p.stroke()
    }
    guard edge != .none else { return body }
    let down = edge == .bottom
    let r = NSRect(x: tipX - art.tailWidth / 2, y: down ? 0 : bounds.maxY - th - art.tailOverlap, width: art.tailWidth, height: th + art.tailOverlap)
    if !art.whole(warn ? "bubble_tail_danger" : "bubble_tail", in: r, flipX: tipX < bounds.midX, flipY: !down) {
        let apex = NSPoint(x: tipX, y: down ? 1 : bounds.maxY - 1)
        let join = down ? body.minY + width : body.maxY - width        // 판 테두리를 덮어 이음새를 없앤다
        let l = NSPoint(x: r.minX + 2, y: join), rt = NSPoint(x: r.maxX - 2, y: join)
        let fill = NSBezierPath(); fill.move(to: l); fill.line(to: apex); fill.line(to: rt); fill.close()
        Palette.panel.setFill(); fill.fill()
        let edges = NSBezierPath(); edges.move(to: l); edges.line(to: apex); edges.line(to: rt)
        edges.lineWidth = width; edges.lineJoinStyle = .round; stroke.setStroke(); edges.stroke()
    }
    return body
}

// MARK: - 버튼
final class BubbleButton: NSButton {
    var artName = ""
    var fillColor = Palette.memo { didSet { needsDisplay = true } }
    var inkColor = Palette.text
    var label = "" { didSet { needsDisplay = true; setAccessibilityLabel(label) } }
    var fontSize: CGFloat = 13
    var stretches = true

    override var isFlipped: Bool { false }
    override func draw(_ dirtyRect: NSRect) {
        let art = BubbleArt.shared
        let drawn = stretches ? art.nine(artName, in: bounds) : art.whole(artName, in: bounds)
        if !drawn {
            let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: bounds.height / 2 - 1, yRadius: bounds.height / 2 - 1)
            fillColor.setFill(); p.fill()
            Palette.line.setStroke(); p.lineWidth = 2; p.stroke()
        }
        if isHighlighted {
            NSColor(white: 0, alpha: 0.18).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: bounds.height / 2 - 1, yRadius: bounds.height / 2 - 1).fill()
        }
        if drawn && !stretches { return }       // ◀▶ 그림에는 모양이 이미 있음
        let para = NSMutableParagraphStyle()
        para.alignment = .center; para.lineBreakMode = .byTruncatingMiddle
        var size = fontSize
        var attrs: [NSAttributedString.Key: Any] = [.font: NSFont.boldSystemFont(ofSize: size), .foregroundColor: inkColor, .paragraphStyle: para]
        let room = bounds.width - (stretches ? 12 : 0)
        while size > 11, (label as NSString).size(withAttributes: attrs).width > room {      // 긴 번역은 조금 줄인다
            size -= 1; attrs[.font] = NSFont.boldSystemFont(ofSize: size)
        }
        let h = (label as NSString).size(withAttributes: attrs).height
        (label as NSString).draw(in: NSRect(x: stretches ? 6 : 0, y: (bounds.height - h) / 2, width: room, height: h), withAttributes: attrs)
    }
}

// MARK: - 말풍선
final class BubbleView: NSView {
    static let width: CGFloat = 320, minHeight: CGFloat = 200, maxHeight: CGFloat = 420
    static let textFont = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    private static let pad: CGFloat = 14

    let header = NSTextField(labelWithString: "")
    let counter = NSTextField(labelWithString: "")
    let warnLabel = NSTextField(labelWithString: "")
    let info = NSTextField(labelWithString: "")          // 남은 시간
    let scroll = NSTextView.scrollableTextView()
    let allowButton = BubbleButton(), denyButton = BubbleButton(), memoButton = BubbleButton(), alwaysButton = BubbleButton()
    let prevButton = BubbleButton(), nextButton = BubbleButton(), memoSend = BubbleButton()
    let memoField = NSTextField(string: "")
    var textView: NSTextView { scroll.documentView as! NSTextView }

    var edge = TailEdge.bottom { didSet { if edge != oldValue { relayout() } } }
    var tipX: CGFloat = width - BubblePlacer.tipInset { didSet { needsDisplay = true } }
    var warn = false { didSet { warnLabel.isHidden = !warn; needsDisplay = true } }
    var alwaysText = "" { didSet { alwaysButton.label = alwaysText; alwaysButton.toolTip = alwaysText } }
    var onMemoChange: (() -> Void)?
    var memoMode = false { didSet { layoutRows(); onMemoChange?() } }
    var hasAlways = false { didSet { layoutRows() } }
    private var boxRect = NSRect.zero

    override init(frame: NSRect) {
        super.init(frame: frame)
        func button(_ b: BubbleButton, _ art: String, _ color: NSColor, _ title: String, ink: NSColor = Palette.text) {
            b.artName = art; b.fillColor = color; b.label = title; b.inkColor = ink
            b.isBordered = false; b.title = ""
            addSubview(b)                    // 단축키 없음: keyEquivalent 지정하지 않는다
        }
        for (f, size, bold) in [(header, 11.0, true), (counter, 11.0, false), (warnLabel, 11.0, true), (info, 11.0, false)] {
            f.font = bold ? .boldSystemFont(ofSize: size) : .systemFont(ofSize: size)
            f.textColor = Palette.text
            f.lineBreakMode = .byTruncatingMiddle
            addSubview(f)
        }
        counter.alignment = .center; info.alignment = .right
        warnLabel.textColor = Palette.danger; warnLabel.isHidden = true
        scroll.borderType = .noBorder; scroll.drawsBackground = false
        scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        scroll.scrollerStyle = .legacy          // 넘칠 때는 막대가 늘 보이게(뒤에 더 있다는 표시)
        let tv = textView
        tv.isEditable = false; tv.isSelectable = true; tv.drawsBackground = false
        tv.font = BubbleView.textFont; tv.textColor = Palette.text
        addSubview(scroll)
        button(denyButton, "btn_deny", Palette.deny, L("Deny"))
        button(memoButton, "btn_memo", Palette.memo, L("Add note"))
        button(allowButton, "btn_allow", Palette.allow, L("Allow"))
        button(alwaysButton, "btn_always", Palette.always, L("Always allow"), ink: .white)
        button(prevButton, "btn_prev", Palette.field, "◀")
        button(nextButton, "btn_next", Palette.field, "▶")
        button(memoSend, "btn_deny", Palette.deny, L("Deny with note"))
        for b in [prevButton, nextButton] { b.stretches = false; b.fontSize = 11 }
        memoSend.fontSize = 12
        memoField.placeholderString = L("Note for Claude")
        // 입력칸은 Enter를 눌렀을 때만 보낸다. 기본값은 입력을 마치기만 해도(취소·다음 요청) 보내서 거부가 나간다
        memoField.cell?.sendsActionOnEndEditing = false
        memoField.font = .systemFont(ofSize: 12)
        memoField.textColor = Palette.text; memoField.backgroundColor = .white
        memoField.appearance = NSAppearance(named: .aqua)
        scroll.appearance = NSAppearance(named: .aqua)
        addSubview(memoField)
        layoutRows()
        relayout()
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: 높이
    private var chrome: CGFloat {          // 명령어 칸을 뺀 높이
        BubbleArt.shared.tailHeight + 8 + 18 + 4 + 36 + 8 + (hasAlways ? 38 : 0) + 28 + 8 + 4
    }
    private var strip: CGFloat { max(BubbleArt.shared.tagSize.height, BubbleArt.shared.dotsSize.height) + 6 }   // 칸 위 장식 줄

    /// 지금 내용에 맞는 높이(200~420)
    func fittingHeight() -> CGFloat {
        let s = textView.string
        var textHeight = BubbleView.maxHeight
        if s.utf16.count < 4000 {          // 아주 긴 것은 재지 않고 최대 높이
            let boxWidth = BubbleView.width - 2 * BubbleView.pad - 12
            let storage = NSTextStorage(string: s, attributes: [.font: BubbleView.textFont])
            let manager = NSLayoutManager(), container = NSTextContainer(size: NSSize(width: boxWidth, height: .greatestFiniteMagnitude))
            manager.addTextContainer(container); storage.addLayoutManager(manager)
            manager.ensureLayout(for: container)
            textHeight = ceil(manager.usedRect(for: container).height)
        }
        let want = chrome + strip + max(textHeight, 18) + 10
        return min(BubbleView.maxHeight, max(BubbleView.minHeight, want))
    }

    // MARK: 배치 (아래쪽 버튼은 바닥에서, 머리줄은 위에서 잰다)
    func relayout() {
        let art = BubbleArt.shared, pad = BubbleView.pad, w = bounds.width
        let base: CGFloat = edge == .top ? 0 : art.tailHeight
        let top = base + bounds.height - art.tailHeight
        let inner = w - 2 * pad
        info.frame = NSRect(x: w - pad - 100, y: base + 9, width: 100, height: 15)
        warnLabel.frame = NSRect(x: pad + 2, y: base + 9, width: inner - 108, height: 15)
        let row = base + 30
        let bw = (inner - 16) / 3
        denyButton.frame = NSRect(x: pad, y: row, width: bw, height: 36)
        memoButton.frame = memoMode ? NSRect(x: pad, y: row, width: 36, height: 36) : NSRect(x: pad + bw + 8, y: row, width: bw, height: 36)
        allowButton.frame = NSRect(x: pad + 2 * (bw + 8), y: row, width: bw, height: 36)
        memoSend.frame = NSRect(x: w - pad - 108, y: row, width: 108, height: 36)
        memoField.frame = NSRect(x: pad + 42, y: row + 6, width: inner - 42 - 114, height: 24)
        alwaysButton.frame = NSRect(x: pad, y: base + 72, width: inner, height: 32)
        let headY = top - 8 - 28
        let nav = !prevButton.isHidden
        header.frame = NSRect(x: pad + 2, y: headY + 6, width: inner - 4 - (nav ? 100 : 0), height: 15)
        prevButton.frame = NSRect(x: w - pad - 96, y: headY + 2, width: 24, height: 24)
        counter.frame = NSRect(x: w - pad - 72, y: headY + 6, width: 48, height: 15)
        nextButton.frame = NSRect(x: w - pad - 24, y: headY + 2, width: 24, height: 24)
        let boxY = base + (hasAlways ? 112 : 74)
        boxRect = NSRect(x: pad, y: boxY, width: inner, height: max(0, headY - 4 - boxY))
        scroll.frame = NSRect(x: boxRect.minX + 6, y: boxRect.minY + 4, width: boxRect.width - 12, height: max(0, boxRect.height - strip - 4))
        needsDisplay = true
    }
    override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); relayout() }

    func layoutRows() {
        alwaysButton.isHidden = memoMode || !hasAlways
        denyButton.isHidden = memoMode; allowButton.isHidden = memoMode
        memoField.isHidden = !memoMode; memoSend.isHidden = !memoMode
        memoButton.label = memoMode ? "✕" : L("Add note")
        memoButton.toolTip = memoMode ? L("Cancel") : nil
        relayout()
    }

    // MARK: 그리기
    override func draw(_ dirtyRect: NSRect) {
        let art = BubbleArt.shared
        drawPanel(bounds, edge: edge, tipX: tipX, warn: warn)
        if !art.nine("cmd_box", in: boxRect) {
            let p = NSBezierPath(roundedRect: boxRect.insetBy(dx: 1, dy: 1), xRadius: 12, yRadius: 12)
            Palette.field.setFill(); p.fill()
            Palette.line.setStroke(); p.lineWidth = 2; p.stroke()
        }
        let tag = NSRect(x: boxRect.minX + 8, y: boxRect.maxY - 4 - art.tagSize.height, width: art.tagSize.width, height: art.tagSize.height)
        if !art.whole("cmd_tag", in: tag) {
            Palette.line.setFill(); NSBezierPath(roundedRect: tag, xRadius: 6, yRadius: 6).fill()
            let a: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .bold), .foregroundColor: Palette.panel]
            let s = ">_" as NSString, sz = s.size(withAttributes: a)
            s.draw(at: NSPoint(x: tag.midX - sz.width / 2, y: tag.midY - sz.height / 2), withAttributes: a)
        }
        let ds = art.dotsSize
        let dots = NSRect(x: boxRect.maxX - 10 - ds.width, y: tag.midY - ds.height / 2, width: ds.width, height: ds.height)
        if !art.whole("cmd_dots", in: dots) {
            Palette.memo.setFill()
            for i in 0..<3 { NSBezierPath(ovalIn: NSRect(x: dots.minX + CGFloat(i) * 13 + 2, y: dots.midY - 4, width: 8, height: 8)).fill() }
        }
    }
}

// MARK: - 작업 끝 작은 말풍선
final class ToastView: NSView {
    static let height: CGFloat = 54
    private let label = NSTextField(labelWithString: "")
    var edge = TailEdge.bottom { didSet { layoutLabel() } }
    var tipX: CGFloat = 156 { didSet { needsDisplay = true } }
    var text = "" { didSet { label.stringValue = text } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        label.font = .boldSystemFont(ofSize: 12)
        label.textColor = Palette.text
        label.alignment = .center
        label.lineBreakMode = .byTruncatingMiddle
        addSubview(label)
    }
    required init?(coder: NSCoder) { fatalError() }
    var fittingWidth: CGFloat { max(120, min(BubbleView.width, ceil(label.intrinsicContentSize.width) + 36)) }
    private func layoutLabel() {
        let th = BubbleArt.shared.tailHeight
        let base: CGFloat = edge == .top ? 0 : th
        label.frame = NSRect(x: 12, y: base + (bounds.height - th - 17) / 2, width: bounds.width - 24, height: 17)
        needsDisplay = true
    }
    override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); layoutLabel() }
    override func draw(_ dirtyRect: NSRect) { drawPanel(bounds, edge: edge, tipX: tipX, warn: false, radius: 14) }
}
