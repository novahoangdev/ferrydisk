// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (C) 2026 Ferrydisk contributors

import DiskArbitration
import Foundation

/// One NTFS partition that is currently connected.
struct NTFSVolume: Equatable {
    let bsd: String            // e.g. disk8s1
    let wholeDisk: String      // e.g. disk8
    let label: String          // NTFS volume label
    let size: Int64
    let isInternal: Bool
    var systemMount: String?   // macOS read-only mount, if any
    var rwMount: String?       // our read-write mount, if any

    var displayName: String { label.isEmpty ? bsd : label }
    var isReadWrite: Bool { rwMount != nil }
    var mountPath: String? { rwMount ?? systemMount }
}

/// Watches DiskArbitration for NTFS partitions. Purely event driven: nothing runs
/// while no disk is plugged, unplugged, mounted or unmounted.
final class DiskWatcher {
    var onChange: (() -> Void)?
    var onAppear: ((String) -> Void)?
    var onDisappear: ((String) -> Void)?

    private let session: DASession
    private var disks: [String: DADisk] = [:]
    private var pending: DispatchWorkItem?

    init() {
        session = DASessionCreate(kCFAllocatorDefault)!
        DASessionSetDispatchQueue(session, .main)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        DARegisterDiskAppearedCallback(session, nil, { disk, ctx in
            Unmanaged<DiskWatcher>.fromOpaque(ctx!).takeUnretainedValue().appeared(disk)
        }, ctx)
        DARegisterDiskDisappearedCallback(session, nil, { disk, ctx in
            Unmanaged<DiskWatcher>.fromOpaque(ctx!).takeUnretainedValue().disappeared(disk)
        }, ctx)
        DARegisterDiskDescriptionChangedCallback(session, nil, nil, { disk, _, ctx in
            Unmanaged<DiskWatcher>.fromOpaque(ctx!).takeUnretainedValue().changed(disk)
        }, ctx)
    }

    private func bsdName(_ disk: DADisk) -> String? {
        guard let c = DADiskGetBSDName(disk) else { return nil }
        let name = String(cString: c)
        return name.range(of: #"^disk\d+s\d+$"#, options: .regularExpression) != nil ? name : nil
    }

    private func appeared(_ disk: DADisk) {
        guard let bsd = bsdName(disk) else { return }
        disks[bsd] = disk
        if isNTFS(disk) { onAppear?(bsd) }
        scheduleChange()
    }

    private func disappeared(_ disk: DADisk) {
        guard let bsd = bsdName(disk) else { return }
        let wasNTFS = disks[bsd].map(isNTFS) ?? false
        disks[bsd] = nil
        if wasNTFS { onDisappear?(bsd) }
        scheduleChange()
    }

    private func changed(_ disk: DADisk) {
        guard let bsd = bsdName(disk) else { return }
        disks[bsd] = disk
        if isNTFS(disk) { onAppear?(bsd) }
        scheduleChange()
    }

    /// Coalesce bursts of events (one plug-in fires several) into one refresh.
    func scheduleChange() {
        pending?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.onChange?() }
        pending = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: item)
    }

    private func desc(_ disk: DADisk) -> [String: Any] {
        (DADiskCopyDescription(disk) as? [String: Any]) ?? [:]
    }

    private func isNTFS(_ disk: DADisk) -> Bool {
        (desc(disk)[kDADiskDescriptionVolumeKindKey as String] as? String)?.lowercased() == "ntfs"
    }

    /// Snapshot of the DiskArbitration state. Call on the main queue.
    func snapshot() -> [(bsd: String, whole: String, desc: [String: Any])] {
        disks.compactMap { bsd, disk in
            let d = desc(disk)
            guard (d[kDADiskDescriptionVolumeKindKey as String] as? String)?.lowercased() == "ntfs" else { return nil }
            let whole = DADiskCopyWholeDisk(disk).flatMap { DADiskGetBSDName($0).map { String(cString: $0) } }
                ?? bsd.replacingOccurrences(of: #"s\d+$"#, with: "", options: .regularExpression)
            return (bsd, whole, d)
        }
    }

    /// Builds the volume list, with read-write mounts filled in from running engines.
    /// Safe to call off the main queue.
    static func volumes(from snap: [(bsd: String, whole: String, desc: [String: Any])]) -> [NTFSVolume] {
        let engines = snap.isEmpty ? [:] : EngineProcesses.running()
        let mounts = Mounts.all()
        return snap.map { bsd, whole, d in
            var rw: String? = nil
            if let mp = engines[bsd], mounts[mp] != nil { rw = mp }
            return NTFSVolume(
                bsd: bsd,
                wholeDisk: whole,
                label: d[kDADiskDescriptionVolumeNameKey as String] as? String ?? "",
                size: (d[kDADiskDescriptionMediaSizeKey as String] as? NSNumber)?.int64Value ?? 0,
                isInternal: d[kDADiskDescriptionDeviceInternalKey as String] as? Bool ?? false,
                systemMount: (d[kDADiskDescriptionVolumePathKey as String] as? URL)?.path,
                rwMount: rw)
        }.sorted { ($0.wholeDisk, $0.bsd) < ($1.wholeDisk, $1.bsd) }
    }
}

enum Mounts {
    /// All mount points, straight from the kernel (no subprocess).
    static func all() -> [String: String] {
        var buf: UnsafeMutablePointer<statfs>?
        let n = getmntinfo(&buf, MNT_NOWAIT)
        var map: [String: String] = [:]
        guard n > 0, let buf else { return map }
        for i in 0..<Int(n) {
            var s = buf[i]
            let on = withUnsafePointer(to: &s.f_mntonname) { $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) } }
            let from = withUnsafePointer(to: &s.f_mntfromname) { $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) } }
            map[on] = from
        }
        return map
    }

    static func isMounted(_ path: String) -> Bool { all()[path] != nil }

    static func freeSpace(_ path: String) -> Int64? {
        var s = statfs()
        guard statfs(path, &s) == 0 else { return nil }
        return Int64(s.f_bavail) * Int64(s.f_bsize)
    }
}

/// Finds our running ntfs-3g engines and which partition / mount point each serves.
/// Only processes whose executable is an Ferrydisk engine count (any copy of the
/// app, so mounts survive moving the app from the DMG to /Applications).
enum EngineProcesses {
    struct Engine { let pid: Int32; let bsd: String; let mountPoint: String }

    static func list() -> [Engine] {
        let r = Shell.run("/bin/ps", ["-axww", "-o", "pid=,command="], timeout: 10)
        let re = try! NSRegularExpression(
            pattern: #"^\s*(\d+) /.*/Contents/MacOS/ntfs-3g -o .* /dev/(disk\d+s\d+) (/.+)$"#)
        return r.output.split(separator: "\n").compactMap { line in
            let s = String(line)
            guard let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
                  let a = Range(m.range(at: 1), in: s), let b = Range(m.range(at: 2), in: s),
                  let c = Range(m.range(at: 3), in: s), let pid = Int32(s[a]) else { return nil }
            return Engine(pid: pid, bsd: String(s[b]), mountPoint: String(s[c]))
        }
    }

    /// bsd name -> mount point
    static func running() -> [String: String] {
        Dictionary(list().map { ($0.bsd, $0.mountPoint) }, uniquingKeysWith: { a, _ in a })
    }

    static func pids(for bsd: String) -> [Int32] {
        list().filter { $0.bsd == bsd }.map(\.pid)
    }
}
