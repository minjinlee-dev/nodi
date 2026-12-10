// 원본 그림에서 얼굴 부분을 잘라 앱 아이콘 묶음(.iconset)을 만든다: swift tools/make_icon.swift <원본.png> <출력.iconset>
import AppKit

let args = CommandLine.arguments
guard args.count == 3, let img = NSImage(contentsOfFile: args[1]),
      let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil),
      let face = cg.cropping(to: CGRect(x: CGFloat(cg.width) * 0.236, y: CGFloat(cg.height) * 0.075,
                                        width: CGFloat(cg.width) * 0.53, height: CGFloat(cg.height) * 0.53)) else {
    fputs("아이콘 원본을 읽지 못했습니다.\n", stderr); exit(1)
}
let out = URL(fileURLWithPath: args[2])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let n = base * scale
        let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.interpolationQuality = .high
        let s = CGFloat(n)
        let r = CGRect(x: s * 100 / 1024, y: s * 100 / 1024, width: s * 824 / 1024, height: s * 824 / 1024)   // 맥 아이콘 여백
        ctx.addPath(CGPath(roundedRect: r, cornerWidth: s * 185 / 1024, cornerHeight: s * 185 / 1024, transform: nil))
        ctx.clip()
        ctx.setFillColor(CGColor(srgbRed: 1.0, green: 0.93, blue: 0.82, alpha: 1))   // 연한 크림색 바탕
        ctx.fill(r)
        ctx.draw(face, in: r)
        let png = NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
        try png.write(to: out.appendingPathComponent("icon_\(base)x\(base)\(scale == 2 ? "@2x" : "").png"))
    }
}
