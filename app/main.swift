// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (C) 2026 Ferrydisk contributors

import AppKit
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private let watcher = DiskWatcher()
    private let work = DispatchQueue(label: "ferrydisk.work", qos: .userInitiated)

    private var volumes: [NTFSVolume] = []
    private var busy: [String: String] = [:]          // bsd -> what we're doing
    private var userChoseReadOnly = Set<String>()    // don't auto-mount these until replugged
    private var ready = false
    private var setupStatus: String?

    private let defaults = UserDefaults.standard
    private var autoMount: Bool {
        get { defaults.object(forKey: "autoMount") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "autoMount") }
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
        updateIcon()

        watcher.onChange = { [weak self] in self?.refresh() }
        watcher.onAppear = { [weak self] bsd in self?.maybeAutoMount(bsd) }
        watcher.onDisappear = { [weak self] bsd in self?.diskGone(bsd) }

        work.async {
            let ok = Setup.isReady()
            DispatchQueue.main.async {
                self.ready = ok
                self.refresh()
                if !ok { self.offerSetup(firstRun: true) }
            }
        }
    }

    // MARK: state

    private func refresh() {
        let snap = watcher.snapshot()
        work.async {
            let v = DiskWatcher.volumes(from: snap)
            DispatchQueue.main.async {
                self.volumes = v
                self.tidyLostMounts(v)
                self.updateIcon()
                for vol in v { self.maybeAutoMount(vol.bsd) }
            }
        }
    }

    /// bsd -> mount point of read-write mounts we've seen, to notice when they go away.
    private var knownRW: [String: String] = [:]

    private func tidyLostMounts(_ v: [NTFSVolume]) {
        for (bsd, mp) in knownRW where busy[bsd] == nil {
            let still = v.first { $0.bsd == bsd }
            if still?.rwMount == nil {
                knownRW[bsd] = nil
                work.async { Mounter.tidyAfterExternalUnmount(bsd: bsd, mountPoint: mp) }
            }
        }
        for vol in v { if let mp = vol.rwMount { knownRW[vol.bsd] = mp } }
    }

    private func updateIcon() {
        let anyRW = volumes.contains { $0.isReadWrite }
        let name = anyRW ? "externaldrive.fill.badge.checkmark" : "externaldrive"
        let img = NSImage(systemSymbolName: name, accessibilityDescription: "Ferrydisk")
        img?.isTemplate = true
        statusItem.button?.image = img
        statusItem.button?.toolTip = anyRW ? tr("Ferrydisk — read–write", "Ferrydisk — đang đọc–ghi") : "Ferrydisk"
    }

    private func maybeAutoMount(_ bsd: String) {
        guard ready, autoMount, busy[bsd] == nil, !userChoseReadOnly.contains(bsd),
              let v = volumes.first(where: { $0.bsd == bsd }),
              v.systemMount != nil, !v.isReadWrite, !v.isInternal else { return }
        mount(v, interactive: false)
    }

    private func diskGone(_ bsd: String) {
        userChoseReadOnly.remove(bsd)
        // unplugged without ejecting: drop the dead mount so Finder doesn't hang on it
        if let v = volumes.first(where: { $0.bsd == bsd }), v.isReadWrite {
            work.async { try? Mounter.unmountReadWrite(v, force: true) }
        }
    }

    // MARK: actions

    private func mount(_ v: NTFSVolume, interactive: Bool, removeHibernation: Bool = false) {
        guard ready else { offerSetup(firstRun: false); return }
        busy[v.bsd] = tr("Enabling read–write…", "Đang bật đọc–ghi…")
        work.async {
            let result = Result { try Mounter.mountReadWrite(v, removeHibernation: removeHibernation) }
            DispatchQueue.main.async {
                self.busy[v.bsd] = nil
                self.refresh()
                switch result {
                case .success(let path):
                    if interactive { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
                case .failure(let e as MountError):
                    self.userChoseReadOnly.insert(v.bsd)   // don't retry in a loop
                    self.showMountError(e, volume: v)
                case .failure(let e):
                    self.userChoseReadOnly.insert(v.bsd)
                    self.alert(tr("Error", "Lỗi"), e.localizedDescription)
                }
            }
        }
    }

    private func showMountError(_ e: MountError, volume v: NTFSVolume) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "\(v.displayName): \(e.title)"
        a.informativeText = e.message
        a.alertStyle = .warning
        if case .windowsHibernated = e {
            a.addButton(withTitle: tr("Keep read-only", "Để chỉ đọc"))
            a.addButton(withTitle: tr("Enable read–write anyway", "Vẫn mở đọc–ghi"))
            if a.runModal() == .alertSecondButtonReturn {
                userChoseReadOnly.remove(v.bsd)
                mount(v, interactive: true, removeHibernation: true)
            }
        } else if case .notSetUp = e {
            offerSetup(firstRun: false)
        } else {
            a.addButton(withTitle: "OK")
            a.runModal()
        }
    }

    private func runOp(_ v: NTFSVolume, _ label: String, _ op: @escaping () throws -> Void) {
        busy[v.bsd] = label
        work.async {
            let result = Result { try op() }
            DispatchQueue.main.async {
                self.busy[v.bsd] = nil
                self.refresh()
                if case .failure(let e) = result {
                    let me = e as? MountError
                    self.alert(me?.title ?? tr("Error", "Lỗi"), me?.message ?? e.localizedDescription)
                }
            }
        }
    }

    @objc private func openVolume(_ sender: NSMenuItem) {
        guard let v = sender.representedObject as? NTFSVolume.Box, let p = v.value.mountPath else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: p))
    }

    @objc private func mountRW(_ sender: NSMenuItem) {
        guard let v = (sender.representedObject as? NTFSVolume.Box)?.value else { return }
        userChoseReadOnly.remove(v.bsd)
        mount(v, interactive: true)
    }

    @objc private func toReadOnly(_ sender: NSMenuItem) {
        guard let v = (sender.representedObject as? NTFSVolume.Box)?.value else { return }
        userChoseReadOnly.insert(v.bsd)
        runOp(v, tr("Switching to read-only…", "Đang chuyển về chỉ đọc…")) { try Mounter.switchToReadOnly(v) }
    }

    @objc private func eject(_ sender: NSMenuItem) {
        guard let v = (sender.representedObject as? NTFSVolume.Box)?.value else { return }
        let all = volumes
        runOp(v, tr("Finishing writes and ejecting…", "Đang ghi nốt dữ liệu và tháo ổ…")) { try Mounter.eject(v, all: all) }
    }

    @objc private func toggleAutoMount(_ sender: NSMenuItem) {
        autoMount.toggle()
        if autoMount { userChoseReadOnly.removeAll(); refresh() }
    }

    @objc private func toggleLogin(_ sender: NSMenuItem) {
        let svc = SMAppService.mainApp
        do {
            if svc.status == .enabled { try svc.unregister() } else { try svc.register() }
        } catch {
            alert(tr("Couldn’t change the login setting", "Không đổi được cài đặt khởi động"), error.localizedDescription)
        }
    }

    @objc private func setLanguage(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let l = Language(rawValue: raw) else { return }
        Language.setting = l
        updateIcon()   // tooltip text
    }

    @objc private func setupClicked(_ sender: NSMenuItem) { offerSetup(firstRun: false) }

    @objc private func openLogs(_ sender: NSMenuItem) { NSWorkspace.shared.open(Paths.logs) }

    @objc private func uninstallClicked(_ sender: NSMenuItem) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = tr("Remove the system components?", "Gỡ phần cài đặt hệ thống?")
        a.informativeText = tr("Drives mounted read–write are unmounted first. fuse-t is kept (remove it with /Library/Application Support/fuse-t/uninstall.sh if you want).",
                               "Các ổ đang đọc–ghi sẽ được tháo trước. fuse-t vẫn được giữ lại (gỡ bằng /Library/Application Support/fuse-t/uninstall.sh nếu muốn).")
        a.addButton(withTitle: tr("Remove", "Gỡ"))
        a.addButton(withTitle: tr("Cancel", "Hủy"))
        guard a.runModal() == .alertFirstButtonReturn else { return }
        for v in volumes where v.isReadWrite { try? Mounter.switchToReadOnly(v) }
        if let e = Setup.uninstall() { alert(tr("Uninstall failed", "Gỡ thất bại"), e.localizedDescription) }
        ready = false
        refresh()
    }

    @objc private func quit(_ sender: NSMenuItem) {
        let rw = volumes.filter { $0.isReadWrite }
        if !rw.isEmpty {
            NSApp.activate(ignoringOtherApps: true)
            let a = NSAlert()
            a.messageText = tr("A drive is still mounted read–write", "Ổ vẫn đang mở đọc–ghi")
            a.informativeText = tr("Quitting doesn’t affect mounted drives: you can keep copying and deleting. Eject them in Finder, or reopen the app to eject, before unplugging.",
                                   "Thoát app không ảnh hưởng ổ đang mở: vẫn copy/xóa được bình thường. Nhớ tháo ổ trong Finder hoặc mở lại app để tháo trước khi rút cáp.")
            a.addButton(withTitle: tr("Quit", "Thoát"))
            a.addButton(withTitle: tr("Cancel", "Hủy"))
            guard a.runModal() == .alertFirstButtonReturn else { return }
        }
        NSApp.terminate(nil)
    }

    // MARK: setup

    private func offerSetup(firstRun: Bool) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = firstRun ? tr("Welcome! One-time setup needed", "Xin chào! Cần cài đặt một lần")
                                 : tr("Set Up Ferrydisk", "Cài đặt Ferrydisk")
        a.informativeText = tr("""
        To copy, edit and delete files on NTFS drives, Ferrydisk installs two small things:

        • fuse-t: the bridge that lets macOS write to the drive. Free, signed by Apple, no restart needed.
        • A tiny helper, so plugging in a drive later just works without asking for your password.

        macOS will ask for your Mac password once.
        """, """
        Để copy, sửa, xóa được trên ổ NTFS, app cần cài 2 thứ nhỏ:

        • fuse-t: cầu nối giúp macOS ghi ổ. Miễn phí, có chữ ký Apple, không cần khởi động lại máy.
        • Một trợ lý nhỏ để lần sau cắm ổ là dùng được ngay, không phải nhập mật khẩu.

        macOS sẽ hỏi mật khẩu máy một lần.
        """)
        a.addButton(withTitle: tr("Set Up", "Cài đặt"))
        a.addButton(withTitle: tr("Later", "Để sau"))
        guard a.runModal() == .alertFirstButtonReturn else { return }
        Setup.run(progress: { msg in
            DispatchQueue.main.async { self.setupStatus = msg }
        }, done: { err in
            self.setupStatus = nil
            if let err {
                if (err as NSError).code != -128 { self.alert(tr("Setup failed", "Cài đặt thất bại"), err.localizedDescription) }
                return
            }
            self.work.async {
                let ok = Setup.isReady()
                DispatchQueue.main.async {
                    self.ready = ok
                    if ok { self.userChoseReadOnly.removeAll() }
                    self.refresh()
                    if !ok { self.alert(tr("Setup didn’t complete", "Cài đặt chưa hoàn tất"), tr("Please try again, or check the log from the menu.", "Hãy thử lại, hoặc xem log trong menu.")) }
                }
            }
        })
    }

    private func alert(_ title: String, _ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }

    // MARK: menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let fmt = ByteCountFormatter()
        fmt.countStyle = .file

        if let s = setupStatus {
            menu.addItem(disabled(s))
            menu.addItem(.separator())
        } else if !ready {
            menu.addItem(item(tr("⚠️ First-time setup…", "⚠️ Cài đặt lần đầu…"), #selector(setupClicked)))
            menu.addItem(.separator())
        }

        if volumes.isEmpty {
            menu.addItem(disabled(tr("No NTFS drives connected", "Chưa thấy ổ NTFS nào")))
        }
        for v in volumes {
            let box = NTFSVolume.Box(v)
            let header = NSMenuItem()
            let title = NSMutableAttributedString(string: v.displayName,
                                                  attributes: [.font: NSFont.menuFont(ofSize: 0).bold])
            title.append(NSAttributedString(string: "   \(fmt.string(fromByteCount: v.size))",
                                            attributes: [.foregroundColor: NSColor.secondaryLabelColor,
                                                         .font: NSFont.menuFont(ofSize: 0)]))
            header.attributedTitle = title
            header.image = NSImage(systemSymbolName: v.isReadWrite ? "externaldrive.fill.badge.checkmark" : "externaldrive",
                                   accessibilityDescription: nil)
            header.isEnabled = v.mountPath != nil
            header.target = self
            header.action = #selector(openVolume)
            header.representedObject = box
            menu.addItem(header)

            let state: String
            if let b = busy[v.bsd] {
                state = b
            } else if v.isReadWrite {
                let free = v.rwMount.flatMap(Mounts.freeSpace).map { tr(" · \(fmt.string(fromByteCount: $0)) free", " · trống \(fmt.string(fromByteCount: $0))") } ?? ""
                state = tr("● Read–write", "● Đọc–ghi") + free
            } else if v.systemMount != nil {
                state = tr("○ Read-only (macOS)", "○ Chỉ đọc (macOS)")
            } else {
                state = tr("○ Not mounted", "○ Chưa mở")
            }
            menu.addItem(disabled(state, indent: 1))

            if busy[v.bsd] == nil {
                if v.mountPath != nil {
                    menu.addItem(item(tr("Open in Finder", "Mở trong Finder"), #selector(openVolume), box, indent: 1))
                }
                if v.isReadWrite {
                    menu.addItem(item(tr("Switch to read-only", "Về chỉ đọc"), #selector(toReadOnly), box, indent: 1))
                } else {
                    menu.addItem(item(tr("Enable read–write", "Bật đọc–ghi"), #selector(mountRW), box, indent: 1))
                }
                if !v.isInternal {
                    menu.addItem(item(tr("Eject safely", "Tháo ổ an toàn"), #selector(eject), box, indent: 1))
                }
            }
            menu.addItem(.separator())
        }
        if !volumes.isEmpty { menu.removeItem(at: menu.numberOfItems - 1) }

        menu.addItem(.separator())
        let auto = item(tr("Auto-enable read–write when plugged in", "Tự bật đọc–ghi khi cắm ổ"), #selector(toggleAutoMount))
        auto.state = autoMount ? .on : .off
        menu.addItem(auto)
        let login = item(tr("Open at login", "Mở cùng macOS"), #selector(toggleLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)

        // Shown in both languages so it's findable whatever the current one is.
        let lang = NSMenuItem(title: "Language / Ngôn ngữ", action: nil, keyEquivalent: "")
        lang.image = NSImage(systemSymbolName: "globe", accessibilityDescription: nil)
        let langMenu = NSMenu()
        for (l, title) in [(Language.auto, tr("Automatic (system)", "Tự động (theo hệ thống)")),
                           (.en, "English"), (.vi, "Tiếng Việt")] {
            let i = item(title, #selector(setLanguage), l.rawValue)
            i.state = Language.setting == l ? .on : .off
            langMenu.addItem(i)
        }
        lang.submenu = langMenu
        menu.addItem(lang)

        let more = NSMenuItem(title: tr("More", "Thêm"), action: nil, keyEquivalent: "")
        let sub = NSMenu()
        sub.addItem(item(tr("Show logs", "Xem log"), #selector(openLogs)))
        if ready {
            sub.addItem(item(tr("Run setup again…", "Cài đặt lại…"), #selector(setupClicked)))
            sub.addItem(item(tr("Remove system components…", "Gỡ cài đặt hệ thống…"), #selector(uninstallClicked)))
        }
        more.submenu = sub
        menu.addItem(more)
        menu.addItem(.separator())
        menu.addItem(item(tr("Quit Ferrydisk", "Thoát Ferrydisk"), #selector(quit), key: "q"))
    }

    private func item(_ title: String, _ sel: Selector, _ obj: Any? = nil, indent: Int = 0, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        i.target = self
        i.representedObject = obj
        i.indentationLevel = indent
        return i
    }

    private func disabled(_ title: String, indent: Int = 0) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        i.isEnabled = false
        i.indentationLevel = indent
        return i
    }
}

extension NTFSVolume {
    /// NSMenuItem.representedObject wants a class.
    final class Box { let value: NTFSVolume; init(_ v: NTFSVolume) { value = v } }
}

private extension NSFont {
    var bold: NSFont { NSFontManager.shared.convert(self, toHaveTrait: .boldFontMask) }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
