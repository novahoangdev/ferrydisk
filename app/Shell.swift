// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (C) 2026 Ferrydisk contributors

import Foundation

/// Small helpers for running command-line tools.
enum Shell {
    struct Result {
        let status: Int32
        let output: String
        var ok: Bool { status == 0 }
    }

    /// Runs a tool and captures stdout+stderr through a temp file (not a pipe), so
    /// daemons that inherit our file descriptors can never make us hang.
    @discardableResult
    static func run(_ tool: String, _ args: [String], env: [String: String]? = nil, timeout: TimeInterval = 120) -> Result {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        if let env { p.environment = env }
        let logURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferrydisk-\(UUID().uuidString).log")
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: logURL) }
        guard let fh = try? FileHandle(forWritingTo: logURL) else {
            return Result(status: -1, output: "cannot create log file")
        }
        p.standardOutput = fh
        p.standardError = fh
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch {
            try? fh.close()
            return Result(status: -1, output: error.localizedDescription)
        }
        let deadline = Date().addingTimeInterval(timeout)
        while p.isRunning && Date() < deadline { usleep(20_000) }
        if p.isRunning { p.terminate() }
        p.waitUntilExit()
        try? fh.close()
        let out = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
        return Result(status: p.terminationStatus, output: out.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    @discardableResult
    static func diskutil(_ args: String...) -> Result { run("/usr/sbin/diskutil", args) }

    @discardableResult
    static func helper(_ args: String...) -> Result {
        run("/usr/bin/sudo", ["-n", Paths.helper] + args, timeout: 30)
    }
}

enum Paths {
    static let helper = "/usr/local/libexec/ferrydisk/ferrydisk-helper"
    static let nfsServer = "/usr/local/bin/go-nfsv4"   // installed by fuse-t
    static var engine: String { Bundle.main.bundlePath + "/Contents/MacOS/ntfs-3g" }
    static var resources: String { Bundle.main.resourcePath ?? "" }
    static var logs: URL {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/Ferrydisk", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
