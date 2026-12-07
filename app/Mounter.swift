// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (C) 2026 Ferrydisk contributors

import Foundation

enum MountError: Error {
    case notSetUp
    case busy(String)
    case windowsHibernated(String)
    case failed(String)

    var title: String {
        switch self {
        case .notSetUp: return tr("Setup not finished", "Chưa cài đặt xong")
        case .busy: return tr("The drive is in use", "Ổ đang được dùng")
        case .windowsHibernated: return tr("Windows didn’t fully shut down this drive", "Windows chưa tắt hẳn ổ này")
        case .failed: return tr("Couldn’t enable read–write", "Không mở được chế độ đọc–ghi")
        }
    }

    var message: String {
        switch self {
        case .notSetUp:
            return tr("Click “First-time setup…” in the Ferrydisk menu.", "Hãy bấm “Cài đặt lần đầu…” trong menu Ferrydisk.")
        case .busy(let d):
            if d.contains("diskimagesiod") {
                return tr("A .dmg file stored on this drive is open. Eject that disk image in Finder (sidebar, Locations), then click “Enable read–write” again.", "Có một file .dmg nằm trên ổ này đang được mở. Hãy Eject file .dmg đó trong Finder (thanh bên trái, mục Locations) rồi bấm “Bật đọc–ghi” lại.")
            }
            if let r = d.range(of: #"dissented by PID \d+ \(([^)]+)\)"#, options: .regularExpression) {
                let app = (String(d[r]).components(separatedBy: "(").last ?? "").dropLast()
                let name = String((app as Substring).split(separator: "/").last ?? app)
                return tr("“\(name)” has files open on the drive. Close them (or quit the app), then click “Enable read–write” again.",
                          "Ứng dụng “\(name)” đang mở file trên ổ. Hãy đóng file/ứng dụng đó rồi bấm “Bật đọc–ghi” lại.")
            }
            return tr("An app has files open on the drive. Close any files or windows using it and try again.", "Có ứng dụng đang mở file trên ổ. Hãy đóng các file/cửa sổ đang dùng ổ rồi thử lại.") + "\n\n\(d)"
        case .windowsHibernated(let d):
            return tr("""
            The last time this drive was used on Windows, the PC hibernated or had “Fast Startup” on, \
            so Windows still holds unsaved changes for it. Writing now could corrupt data.

            Safest fix: plug the drive into the Windows PC, hold Shift while clicking Shut down, then plug it back into this Mac.

            Or choose “Enable read–write anyway”: Ferrydisk will discard that hibernation state. \
            Anything Windows hadn’t saved to the drive yet will be lost.

            Details: \(d)
            """, """
            Lần cuối dùng trên Windows, máy đã ngủ đông hoặc bật “Fast Startup”, nên Windows vẫn đang giữ dữ liệu của ổ. \
            Ghi vào lúc này có thể làm hỏng dữ liệu.

            Cách an toàn: cắm ổ vào máy Windows, bấm Shut down (giữ phím Shift khi bấm), rồi cắm lại vào Mac.

            Hoặc chọn “Vẫn mở đọc–ghi”: Ferrydisk sẽ xóa trạng thái ngủ đông đó. \
            Những gì Windows chưa kịp lưu xuống ổ sẽ bị mất.

            Chi tiết: \(d)
            """)
        case .failed(let d):
            return d
        }
    }
}

/// Mount / unmount / eject. All methods block, call them off the main thread.
enum Mounter {
    /// Tuned on a 2 GB test volume: 256 KiB NFS transfers are ~3x faster than the
    /// default and keep the engine + NFS server at ~33 MB RAM in total. 1 MiB was
    /// only ~25% faster on SSD and doubles memory; USB drives can't use it anyway.
    static let ioSize = 262_144

    static func mountReadWrite(_ v: NTFSVolume, removeHibernation: Bool = false) throws -> String {
        guard Setup.isReady() else { throw MountError.notSetUp }
        if let rw = v.rwMount { return rw }

        // 1. release the read-only mount macOS made
        //    (Spotlight often holds a freshly plugged volume for a moment, so retry)
        if v.systemMount != nil {
            var r = Shell.diskutil("unmount", "/dev/\(v.bsd)")
            for _ in 0..<4 where !r.ok {
                sleep(1)
                r = Shell.diskutil("unmount", "/dev/\(v.bsd)")
            }
            if !r.ok { throw MountError.busy(r.output) }
        }

        // 2. hand the device to this user and create the mount point
        let name = mountName(for: v)
        let prep = Shell.helper("prepare", v.bsd, name)
        guard prep.ok else {
            remountSystem(v)
            throw MountError.failed(tr("Couldn’t prepare the drive: ", "Không chuẩn bị được ổ: ") + prep.output)
        }
        let mountPoint = "/Volumes/\(name)"

        // 3. start the NTFS engine as the normal user; it forks into the background
        //    once the volume is mounted, so its exit status tells us if it worked
        let volname = name.replacingOccurrences(of: ",", with: " ")
        var opts = [
            "volname=\(volname)",
            "uid=\(getuid())", "gid=\(getgid())",
            "rwsize=\(ioSize)",
            "noatime",           // reads don't cause writes
            "windows_names",     // refuse names Windows can't open (: * ? " < > |)
            "hide_dot_files",    // ._* and .DS_Store stay hidden on Windows
        ]
        if removeHibernation { opts.append("remove_hiberfile") }
        let log = Paths.logs.appendingPathComponent("\(v.bsd).log").path
        var env = ProcessInfo.processInfo.environment
        env["HOME"] = NSHomeDirectory()
        // fuse-t's NFS server (go-nfsv4) is a Go program started by the engine and
        // inherits this environment. Measured: GOGC=50 trims its memory ~15-20% for
        // ~10% less throughput (still >700 MB/s, far above any USB drive). The soft
        // cap stops it from holding 150+ MB after bulk deletes of tens of thousands of
        // files; it only engages under that kind of load.
        env["GOGC"] = "50"
        env["GOMEMLIMIT"] = "128MiB"
        let r = Shell.run(Paths.engine, ["-o", opts.joined(separator: ","), "/dev/\(v.bsd)", mountPoint],
                          env: env, timeout: 60)
        try? (r.output + "\n").appendLine(to: log)

        if r.ok {
            // the NFS mount shows up a moment after the engine detaches
            for _ in 0..<100 {
                if Mounts.isMounted(mountPoint) { return mountPoint }
                usleep(50_000)
            }
        }

        // failed: put everything back the way macOS had it
        for pid in EngineProcesses.pids(for: v.bsd) { kill(pid, SIGTERM) }
        Shell.helper("cleanup", name)
        Shell.helper("release", v.bsd)
        remountSystem(v)

        let out = r.output
        let lower = out.lowercased()
        if lower.contains("hibernat") || lower.contains("fast restart") || lower.contains("windows cache")
            || lower.contains("unsafe state") {
            throw MountError.windowsHibernated(lastLines(out))
        }
        if lower.contains("busy") { throw MountError.busy(lastLines(out)) }
        throw MountError.failed(out.isEmpty ? tr("The engine didn’t respond (code \(r.status)).", "Engine không phản hồi (mã \(r.status)).") : lastLines(out, 8))
    }

    /// Unmount our read-write mount, wait for the engine to flush and exit.
    static func unmountReadWrite(_ v: NTFSVolume, force: Bool = false) throws {
        guard let mp = v.rwMount else { return }
        var r = force ? Shell.run("/sbin/umount", ["-f", mp]) : Shell.diskutil("unmount", mp)
        if !r.ok && !force {
            r = Shell.run("/sbin/umount", [mp])
        }
        if !r.ok && Mounts.isMounted(mp) {
            throw MountError.busy(r.output)
        }
        // the engine writes its last metadata and exits after the unmount
        for _ in 0..<600 {   // up to 30 s
            if EngineProcesses.pids(for: v.bsd).isEmpty { break }
            usleep(50_000)
        }
        let name = (mp as NSString).lastPathComponent
        Shell.helper("cleanup", name)
        Shell.helper("release", v.bsd)
    }

    /// The volume was unmounted behind our back (Finder eject, unplug): tidy up.
    static func tidyAfterExternalUnmount(bsd: String, mountPoint: String) {
        Shell.helper("cleanup", (mountPoint as NSString).lastPathComponent)
        Shell.helper("release", bsd)
    }

    /// Back to the plain read-only mount macOS does by itself.
    static func switchToReadOnly(_ v: NTFSVolume) throws {
        try unmountReadWrite(v)
        remountSystem(v)
    }

    static func eject(_ v: NTFSVolume, all siblings: [NTFSVolume]) throws {
        for s in siblings where s.wholeDisk == v.wholeDisk && s.isReadWrite {
            try unmountReadWrite(s)
        }
        let r = Shell.diskutil("eject", v.wholeDisk)
        guard r.ok else { throw MountError.busy(r.output) }
    }

    static func remountSystem(_ v: NTFSVolume) {
        Shell.diskutil("mount", "/dev/\(v.bsd)")
    }

    /// /Volumes/<label>, or <label> 2, 3… if that name is taken by something else.
    static func mountName(for v: NTFSVolume) -> String {
        var base = v.displayName
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespaces)
        while base.hasPrefix(".") { base.removeFirst() }
        if base.isEmpty { base = v.bsd }
        base = String(base.prefix(100))
        let fm = FileManager.default
        var candidate = base
        var i = 2
        while true {
            let path = "/Volumes/\(candidate)"
            var isDir: ObjCBool = false
            if !fm.fileExists(atPath: path, isDirectory: &isDir) { return candidate }
            if isDir.boolValue, !Mounts.isMounted(path), (try? fm.contentsOfDirectory(atPath: path))?.isEmpty == true {
                return candidate
            }
            candidate = "\(base) \(i)"
            i += 1
        }
    }

    private static func lastLines(_ s: String, _ n: Int = 4) -> String {
        s.split(separator: "\n").suffix(n).joined(separator: "\n")
    }
}

private extension String {
    func appendLine(to path: String) throws {
        let stamp = ISO8601DateFormatter().string(from: Date())
        let data = Data("[\(stamp)] \(self)".utf8)
        if let fh = FileHandle(forWritingAtPath: path) {
            defer { try? fh.close() }
            fh.seekToEndOfFile()
            fh.write(data)
        } else {
            try data.write(to: URL(fileURLWithPath: path))
        }
    }
}
