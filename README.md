<p align="center">
  <img src="docs/icon.png" width="128" alt="Ferrydisk icon">
</p>

<h1 align="center">Ferrydisk</h1>

<p align="center">Read &amp; write Windows (NTFS) drives on your Mac. Copy, rename and delete in Finder like any other disk.</p>

---

macOS can only **read** NTFS drives. Ferrydisk is a small, free menu bar app that makes them writable:

- **Plug in and go**: drives switch to read–write automatically when plugged in.
- **No kernel extension**: no Recovery mode, no lowered security settings, no reboot.
- **Light**: native Swift/AppKit, event driven (no polling). About 27 MB of memory and 0% CPU while idle.
  The engine and bridge add roughly 30–45 MB while a drive is mounted.
- **Fast**: tuned I/O size. A USB drive runs at its own full speed (on SSD test volumes: ~1.7 GB/s write,
  ~2.5 GB/s read).
- **Safe by default**: refuses to write to drives Windows left hibernated (Fast Startup), refuses file names
  Windows can't open, and flushes everything before ejecting.
- **English and Vietnamese** UI (follows the system language, or pick one from the menu).

> [!WARNING]
> Ferrydisk is new. It has been tested on macOS 27 with Apple Silicon, but writing to a file system
> is never risk-free. **Back up important data**, and always eject before unplugging.

## Install

1. Download `Ferrydisk.dmg` from [Releases](../../releases), open it and drag **Ferrydisk** to Applications.
2. Open Ferrydisk. Builds are not notarized yet, so the first time macOS may refuse to open it:
   go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.
3. Click **Set Up** and enter your Mac password once. This installs:
   - [fuse-t](https://www.fuse-t.org/) (downloaded from its official, Apple-notarized release), and
   - a tiny helper so later drives mount without asking for your password.

Requirements: macOS 13 or later on Apple Silicon. (Intel Macs are not supported yet.)

## Use

Ferrydisk lives in the menu bar (a drive icon). Plug in an NTFS drive and it becomes writable in a few
seconds; the icon gets a check mark. From the menu you can:

- **Open in Finder**, **Switch to read-only**, **Enable read–write**
- **Eject safely**: unmounts, waits for all data to be written, then ejects the disk
- **Auto-enable read–write when plugged in**, **Open at login**
- **Language / Ngôn ngữ**: Automatic, English, Tiếng Việt

Quitting the app does not unmount drives; eject them in Finder or from the menu before unplugging.

### Known limitations

- **Windows hibernation / Fast Startup**: if Windows didn't fully shut down, the drive stays read-only
  (writing could corrupt data). Shut Windows down with Shift + Shut down, or choose “Enable read–write
  anyway” to discard the hibernation state.
- **Special Windows entries** (Windows symlinks/junctions, OneDrive “online-only” placeholders) show up
  as symlinks. Finder may skip them when deleting a folder (“some items had to be skipped”); deleting
  them with `rm` in Terminal works.
- Files are served to Finder through fuse-t's local NFS server, so the drive appears as `fuse-t:/<name>`.
- Not notarized yet (needs an Apple Developer ID).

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
with `.`). The NTFS engine itself never runs as root.

## Build from source

Requirements: Xcode (or the Command Line Tools) and `autoconf automake libtool pkgconf`
(`brew install autoconf automake libtool pkgconf`).

```sh
./scripts/build-app.sh     # -> build/Ferrydisk.app and build/Ferrydisk.dmg
```

`scripts/build-ntfs3g.sh` downloads the signed fuse-t installer (only to take its static library and
headers), checks out the pinned ntfs-3g commit into `vendor/`, applies `patches/`, and builds a
self-contained engine that links only to macOS system libraries.

Project layout:

| Path | What |
| --- | --- |
| `app/` | Swift menu bar app (AppKit + DiskArbitration) |
| `resources/` | root helper and one-time install script |
| `patches/` | changes to ntfs-3g |
| `scripts/` | build scripts, icon generator |

## License

Ferrydisk is free software under the [GNU General Public License v2.0 or later](LICENSE).
It bundles ntfs-3g (GPLv2+) and uses fuse-t, which is free for **non-commercial use only**. Because
of that, Ferrydisk must not be sold or bundled into commercial products without a fuse-t commercial
license. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

NTFS and Windows are trademarks of Microsoft Corporation. Ferrydisk is an independent project and is
not affiliated with or endorsed by Microsoft or Apple.
