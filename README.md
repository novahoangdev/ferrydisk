<p align="center">
  <img src="docs/icon.png" width="128" alt="Ferrydisk icon">
</p>

<h1 align="center">Ferrydisk</h1>

<p align="center">Read &amp; write Windows (NTFS) drives on your Mac. Copy, rename and delete in Finder like any other disk.</p>

<p align="center">
  <a href="../../releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/novahoangdev/ferrydisk?label=download"></a>
  <img alt="macOS 13+" src="https://img.shields.io/badge/macOS-13%2B-blue">
  <img alt="Apple Silicon and Intel" src="https://img.shields.io/badge/Apple%20Silicon%20%2B%20Intel-universal-lightgrey">
  <a href="LICENSE"><img alt="License: GPL v2+" src="https://img.shields.io/badge/license-GPL--2.0--or--later-green"></a>
</p>

---

macOS can only **read** NTFS drives. Ferrydisk is a small, free and open-source menu bar app that makes
them writable:

- **Plug in and go**: drives switch to read–write automatically when plugged in.
- **No kernel extension**: no Recovery mode, no lowered security settings, no reboot.
- **Light**: native Swift/AppKit, event driven (no polling). About 27 MB of memory and 0% CPU while idle.
  The engine and bridge add roughly 30–45 MB while a drive is mounted.
- **Fast**: tuned I/O size. A USB drive runs at its own full speed (on SSD test volumes: ~1.7 GB/s write,
  ~2.5 GB/s read).
- **Safe by default**: refuses to write to drives Windows left hibernated (Fast Startup), refuses file names
  Windows can't open, and flushes everything before ejecting.
- **Universal**: one app for Apple Silicon and Intel Macs.
- **English and Vietnamese** UI (follows the system language, or pick one from the menu).

> [!WARNING]
> Ferrydisk is new. It has been tested on macOS 27 (Apple Silicon, and the Intel build under
> Rosetta), but writing to a file system is never risk-free. **Back up important data**, and always
> eject before unplugging.

## Install

1. Download **`Ferrydisk.dmg`** from the [latest release](../../releases/latest), open it and drag
   **Ferrydisk** to Applications.
2. Open Ferrydisk. Builds are not notarized yet, so the first time macOS may refuse to open it:
   go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.
   <details><summary>Or use Terminal</summary>

   ```sh
   xattr -dr com.apple.quarantine /Applications/Ferrydisk.app
   ```
   </details>
3. Click **Set Up** and enter your Mac password once. This installs:
   - [fuse-t](https://www.fuse-t.org/) (downloaded from its official, Apple-notarized release), and
   - a tiny helper so later drives mount without asking for your password.

Requirements: macOS 13 or later, on Apple Silicon or Intel.

## Use

Ferrydisk lives in the menu bar (a drive icon). Plug in an NTFS drive and it becomes writable in a few
seconds; the icon gets a check mark. From the menu you can:

- **Open in Finder**, **Switch to read-only**, **Enable read–write**
- **Eject safely**: unmounts, waits for all data to be written, then ejects the disk
- **Auto-enable read–write when plugged in**, **Open at login**
- **Language / Ngôn ngữ**: Automatic, English, Tiếng Việt
- **More**: show logs, run setup again, remove system components

Quitting the app does not unmount drives; eject them in Finder or from the menu before unplugging.

### Known limitations

- **Windows hibernation / Fast Startup**: if Windows didn't fully shut down, the drive stays read-only
  (writing could corrupt data). Shut Windows down with Shift + Shut down, or choose “Enable read–write
  anyway” to discard the hibernation state.
- **Special Windows entries** (Windows symlinks/junctions, OneDrive “online-only” placeholders) show up
  as symlinks. Finder may skip them when deleting a folder (“some items had to be skipped”); deleting
  them with `rm` in Terminal works.
- **A drive is busy**: if a file on the drive is open (for example a mounted `.dmg`), macOS can't hand
  the drive over. Close it and choose **Enable read–write** again.
- Files are served to Finder through fuse-t's local NFS server, so the drive appears as `fuse-t:/<name>`.
- Not notarized yet (needs an Apple Developer ID).

## FAQ

**Is it free?** Yes, for personal and other non-commercial use. See [License](#license).

**Does it need a kernel extension or reduced security?** No. Everything runs in user space through
fuse-t, which uses a local NFS server instead of a kext.

**Can I still use Paragon NTFS, Tuxera or macFUSE?** Pick one NTFS tool at a time. If another one is
active, it may grab the drive first.

**Is my data sent anywhere?** No. Ferrydisk only talks to the internet once, during setup, to
download the fuse-t installer from its GitHub release.

## Uninstall

Menu → **More → Remove system components…**, then delete the app. fuse-t stays installed; remove it
with `sudo "/Library/Application Support/fuse-t/uninstall.sh"` if you don't need it.

## How it works

```
Finder ──NFS──▶ fuse-t (go-nfsv4) ──FUSE──▶ ntfs-3g ──▶ /dev/diskXsY
                                              ▲
                                    Ferrydisk menu bar app
                     (DiskArbitration events, mount / eject, root helper)
```

1. macOS mounts the NTFS drive read-only, as usual.
2. Ferrydisk unmounts it and asks its root helper to hand the partition's device node to the current
   user and create `/Volumes/<label>`.
3. [ntfs-3g](https://github.com/tuxera/ntfs-3g) mounts it read-write **as the normal user** through
   fuse-t, with `rwsize=262144,noatime,windows_names,hide_dot_files`.
4. Ejecting unmounts, waits for ntfs-3g to flush and exit, gives the device back to root and ejects.

### Security model

The only code that runs as root is `resources/ferrydisk-helper`, a short shell script installed
root-owned at `/usr/local/libexec/ferrydisk/` and allowed (for the installing user only) through
`/etc/sudoers.d/ferrydisk`. It can only:

- `prepare <diskXsY> <name>`: verify the partition really is NTFS, `chown` its device nodes to the
  caller, create `/Volumes/<name>`;
- `release <diskXsY>`: give the device nodes back to `root:operator`;
- `cleanup <name>`: remove `/Volumes/<name>` if it is an empty, unmounted directory.

Every argument is validated (device names must match `diskNsN`, mount names can't contain `/` or start
with `.`). The NTFS engine itself never runs as root. The fuse-t installer is only run after its
Developer ID signature is checked.

## Build from source

Requirements: Xcode (or the Command Line Tools) and `autoconf automake libtool pkgconf`
(`brew install autoconf automake libtool pkgconf`). Works on Apple Silicon and Intel Macs.

```sh
./scripts/build-app.sh     # -> build/Ferrydisk.app and build/Ferrydisk.dmg (universal)
```

`scripts/build-ntfs3g.sh` downloads the signed fuse-t installer (only to take its static library and
headers), checks out the pinned ntfs-3g commit into `vendor/`, applies `patches/`, and builds a
self-contained universal engine (arm64 + x86_64) that links only to macOS system libraries.

Project layout:

| Path | What |
| --- | --- |
| `app/` | Swift menu bar app (AppKit + DiskArbitration) |
| `resources/` | root helper and one-time install script |
| `patches/` | changes to ntfs-3g |
| `scripts/` | build scripts, icon generator |

## Contributing

Bug reports and pull requests are welcome. When reporting a problem, please include your macOS version,
Mac model (Apple Silicon or Intel) and the log from **More → Show logs**
(`~/Library/Logs/Ferrydisk`). Translations are plain `tr("English", "Tiếng Việt")` calls in `app/`.

## Acknowledgements

- [ntfs-3g](https://github.com/tuxera/ntfs-3g) and its authors, for the NTFS driver.
- [fuse-t](https://www.fuse-t.org/) and its [ntfs-3g port](https://github.com/macos-fuse-t/ntfs-3g),
  for kext-less FUSE on macOS.

## License

Ferrydisk is free software under the [GNU General Public License v2.0 or later](LICENSE).
It bundles ntfs-3g (GPLv2+) and uses fuse-t, which is free for **non-commercial use only**. Because
of that, Ferrydisk must not be sold or bundled into commercial products without a fuse-t commercial
license. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

NTFS and Windows are trademarks of Microsoft Corporation. Ferrydisk is an independent project and is
not affiliated with or endorsed by Microsoft or Apple.
