// "Nodi 연결 관리" 창. 목록의 상태는 언제나 실제 설정 파일을 읽어서 보여 준다.
import Cocoa

final class ConnectionManager: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 360), styleMask: [.titled, .closable], backing: .buffered, defer: false)
    let table = NSTableView()
    let removeButton = NSButton(title: L("Disconnect"), target: nil, action: nil)
    let globalCheck = NSButton(checkboxWithTitle: L("Turn on for all Claude Code sessions"), target: nil, action: nil)
    let note = NSTextField(wrappingLabelWithString: "")
    var folders: [String] = []

    override init() {
        super.init()
        window.title = L("Nodi Connections")
        window.isReleasedWhenClosed = false
        window.delegate = self
        let v = window.contentView!

        let title = NSTextField(labelWithString: L("Connected folders"))
        title.font = .boldSystemFont(ofSize: 13)
        title.frame = NSRect(x: 20, y: 326, width: 300, height: 18)
        v.addSubview(title)

        for (id, name, w) in [("folder", L("Folder"), 340.0), ("state", L("Status"), 160.0)] {
            let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            c.title = name; c.width = w
            table.addTableColumn(c)
        }
        table.dataSource = self; table.delegate = self
        let scroll = NSScrollView(frame: NSRect(x: 20, y: 150, width: 520, height: 168))
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        v.addSubview(scroll)

        let add = NSButton(title: L("Add Folder"), target: self, action: #selector(addFolder))
        add.frame = NSRect(x: 14, y: 110, width: 100, height: 32)
        removeButton.target = self; removeButton.action = #selector(removeFolder)
        removeButton.frame = NSRect(x: 114, y: 110, width: 100, height: 32)
        v.addSubview(add); v.addSubview(removeButton)

        globalCheck.target = self; globalCheck.action = #selector(toggleGlobal)
        globalCheck.frame = NSRect(x: 20, y: 76, width: 520, height: 20)
        v.addSubview(globalCheck)

        note.font = .systemFont(ofSize: 11); note.textColor = .secondaryLabelColor
        note.frame = NSRect(x: 20, y: 12, width: 520, height: 56)
        v.addSubview(note)
        window.center()
    }

    func show() {
        reload()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
    func windowDidBecomeKey(_ notification: Notification) { reload() }

    func reload() {
        let selected = table.selectedRow >= 0 && table.selectedRow < folders.count ? folders[table.selectedRow] : nil
        folders = Connections.load()
        table.reloadData()
        if let s = selected, let i = folders.firstIndex(of: s) { table.selectRowIndexes([i], byExtendingSelection: false) }
        removeButton.isEnabled = table.selectedRow >= 0
        let g = HookConfig.state(NodiPaths.globalSettings)
        globalCheck.state = g == .connected ? .on : .off
        let base = L("Connections apply when you next start Claude Code. The original file is kept beside it as .nodi-backup.")
        note.stringValue = g == .broken ? L("⚠ The global settings file is broken, so it won't be changed.") + "\n" + base : base
    }

    func numberOfRows(in tableView: NSTableView) -> Int { folders.count }
    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let folder = folders[row]
        let text: String
        if column?.identifier.rawValue == "folder" { text = (folder as NSString).abbreviatingWithTildeInPath }
        else {
            switch Connections.state(folder) {
            case .connected: text = L("● Connected")
            case .partial: text = L("◐ Partial (add again)")
            case .none: text = L("○ Not connected")
            case .broken: text = L("⚠ Broken settings")
            case .missing: text = L("⚠ Folder missing")
            }
        }
        let f = NSTextField(labelWithString: text)
        f.lineBreakMode = .byTruncatingMiddle
        f.toolTip = folder
        return f
    }
    func tableViewSelectionDidChange(_ notification: Notification) { removeButton.isEnabled = table.selectedRow >= 0 }

    func warn(_ error: Error) {
        let a = NSAlert()
        a.messageText = L("Couldn't apply the change")
        a.informativeText = (error as? ConnectError)?.message ?? error.localizedDescription
        a.beginSheetModal(for: window) { _ in }
    }

    @objc func addFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.allowsMultipleSelection = false
        p.prompt = L("Connect")
        p.message = L("Choose the Claude Code working folder to connect to Nodi.")
        p.beginSheetModal(for: window) { [weak self] r in
            guard r == .OK, let url = p.url, let s = self else { return }
            p.orderOut(nil)
            do { try Connections.add(url.standardizedFileURL.path) } catch { s.warn(error) }
            s.reload()
        }
    }

    @objc func removeFolder() {
        let row = table.selectedRow
        guard row >= 0 && row < folders.count else { return }
        do { try Connections.remove(folders[row]) } catch { warn(error) }
        reload()
    }

    @objc func toggleGlobal() {
        let turnOn = !Connections.globalOn
        reload()      // 확인하기 전에는 체크 표시를 실제 상태 그대로 둔다
        if !turnOn {
            do { try HookConfig.disconnect(NodiPaths.globalSettings) } catch { warn(error) }
            reload(); return
        }
        let a = NSAlert()
        a.messageText = L("This applies to all sessions")
        a.informativeText = L("Permission prompts from every Claude Code session on this computer will appear in Nodi.\nFile changed: ~/.claude/settings.json (a copy of the original is kept)")
        a.addButton(withTitle: L("Cancel"))      // 기본 버튼(Enter)은 취소
        a.addButton(withTitle: L("Apply"))
        a.beginSheetModal(for: window) { [weak self] r in
            guard r == .alertSecondButtonReturn, let s = self else { return }
            do { try HookConfig.connect(NodiPaths.globalSettings) } catch { s.warn(error) }
            s.reload()
        }
    }
}
