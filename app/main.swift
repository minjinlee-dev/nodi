// Nodi 시작점. "--selftest"를 붙이면 화면 없이 동작 연결 규칙만 시험하고 끝낸다.
import Cocoa

if CommandLine.arguments.contains("--selftest") {
    runSelfTest()
    RunLoop.main.run()
}
// 두 번 켜지 않기: 먼저 켜진 Nodi가 있으면 그 여우를 보이게 하고 끝낸다
try? FileManager.default.createDirectory(at: NodiPaths.support, withIntermediateDirectories: true)
let lockFile = open(NodiPaths.support.appendingPathComponent("nodi.lock").path, O_CREAT | O_RDWR, 0o600)
if lockFile >= 0 && flock(lockFile, LOCK_EX | LOCK_NB) != 0 {
    DistributedNotificationCenter.default().postNotificationName(Controller.showNotice, object: nil, userInfo: nil, deliverImmediately: true)
    fputs("Nodi: 이미 켜져 있습니다.\n", stderr); exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let controller = Controller()
let delegate = AppDelegate()
delegate.controller = controller
app.delegate = delegate
app.run()
