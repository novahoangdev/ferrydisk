// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (C) 2026 Ferrydisk contributors

import AppKit
import Foundation

/// One-time system setup: fuse-t (the user-space bridge the engine mounts through)
/// plus the tiny root helper and its sudoers rule. Asks for the admin password once.
enum Setup {
    static let fuseTVersion = "1.2.9"
    static var fuseTURL: URL {
        URL(string: "https://github.com/macos-fuse-t/fuse-t/releases/download/\(fuseTVersion)/fuse-t-macos-installer-\(fuseTVersion).pkg")!
    }

    static var hasFuseT: Bool { FileManager.default.isExecutableFile(atPath: Paths.nfsServer) }

    static func isReady() -> Bool {
        guard hasFuseT, FileManager.default.fileExists(atPath: Paths.helper) else { return false }
        return Shell.helper("version").ok
    }

    /// Downloads fuse-t if needed, then runs the installer script as root.
    static func run(progress: @escaping (String) -> Void, done: @escaping (Error?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            var pkgPath = ""
            if !hasFuseT {
                progress(tr("Downloading fuse-t…", "Đang tải fuse-t…"))
                let sem = DispatchSemaphore(value: 0)
                var dlError: Error?
                var tmp: URL?
                URLSession.shared.downloadTask(with: fuseTURL) { url, resp, err in
                    if let url, (resp as? HTTPURLResponse)?.statusCode == 200 {
                        let dest = FileManager.default.temporaryDirectory.appendingPathComponent("fuse-t-\(fuseTVersion).pkg")
                        try? FileManager.default.removeItem(at: dest)
                        do { try FileManager.default.moveItem(at: url, to: dest); tmp = dest } catch { dlError = error }
                    } else {
                        dlError = err ?? NSError(domain: "Ferrydisk", code: 1,
                                                 userInfo: [NSLocalizedDescriptionKey: tr("Couldn’t download fuse-t. Check your internet connection.", "Tải fuse-t thất bại. Kiểm tra kết nối mạng.")])
                    }
                    sem.signal()
                }.resume()
                sem.wait()
                if let dlError { DispatchQueue.main.async { done(dlError) }; return }
                pkgPath = tmp!.path
            }

            progress(tr("Installing…", "Đang cài đặt…"))
            let script = Paths.resources + "/install-system.sh"
            var cmd = "/bin/bash \(shq(script)) install \(shq(NSUserName()))"
            if !pkgPath.isEmpty { cmd += " \(shq(pkgPath))" }
            DispatchQueue.main.async {
                let err = runAsAdmin(cmd, prompt: tr("Ferrydisk needs administrator access once to install the NTFS write driver.", "Ferrydisk cần quyền quản trị một lần để cài driver ghi ổ NTFS."))
                if !pkgPath.isEmpty { try? FileManager.default.removeItem(atPath: pkgPath) }
                done(err)
            }
        }
    }

    static func uninstall() -> Error? {
        runAsAdmin("/bin/bash \(shq(Paths.resources + "/install-system.sh")) uninstall",
                   prompt: tr("Ferrydisk needs administrator access to uninstall.", "Ferrydisk cần quyền quản trị để gỡ cài đặt."))
    }

    /// Standard macOS admin password prompt (Touch ID capable on recent systems).
    private static func runAsAdmin(_ shellCommand: String, prompt: String) -> Error? {
        let source = "do shell script \(asq(shellCommand)) with prompt \(asq(prompt)) with administrator privileges"
        var info: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&info)
        guard let info else { return nil }
        let code = info[NSAppleScript.errorNumber] as? Int ?? 0
        if code == -128 {   // user cancelled
            return NSError(domain: "Ferrydisk", code: -128, userInfo: [NSLocalizedDescriptionKey: tr("Cancelled.", "Đã hủy.")])
        }
        let msg = info[NSAppleScript.errorMessage] as? String ?? tr("Unknown error", "Lỗi không xác định")
        return NSError(domain: "Ferrydisk", code: code, userInfo: [NSLocalizedDescriptionKey: msg])
    }

    /// POSIX shell single-quote.
    private static func shq(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    /// AppleScript string literal.
    private static func asq(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}
