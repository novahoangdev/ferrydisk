# Third-party notices

Ferrydisk itself is licensed under the GNU General Public License v2.0 or later (see `LICENSE`).
It builds on the following projects.

## ntfs-3g (bundled)

- What: the NTFS driver Ferrydisk runs as its engine (`Contents/MacOS/ntfs-3g` in the app).
- Source: <https://github.com/macos-fuse-t/ntfs-3g> (fuse-t fork of <https://github.com/tuxera/ntfs-3g>),
  commit `f0e5cb0274e30334dd03aefb4fd5a14c239e6756`, plus the changes in `patches/`.
- License: GNU General Public License v2 or later (NTFS components); libfuse-lite is LGPLv2.
- Copyright: (C) 2005-2007 Yura Pakhuchiy, (C) 2006-2009 Szabolcs Szakacsits,
  (C) 2007-2022 Jean-Pierre Andre, (C) 2009-2020 Erik Larsson, and other contributors.

The exact source used for every build is the pinned commit above with `patches/` applied by
`scripts/build-ntfs3g.sh`.

## fuse-t (not bundled, downloaded during setup)

- What: user-space FUSE implementation for macOS (local NFS server). Ferrydisk's engine is statically
  linked against fuse-t's `libfuse-t.a`, and at runtime uses the `go-nfsv4` server installed by the
  official fuse-t package, which the app downloads from the fuse-t GitHub releases during setup.
- Website: <https://www.fuse-t.org/>, <https://github.com/macos-fuse-t/fuse-t>
- License: fuse-t's binary distribution is free for **non-commercial** use. Commercial use, or bundling
  fuse-t with commercial software, requires a commercial license from the fuse-t authors. See
  <https://github.com/macos-fuse-t/fuse-t/blob/main/License.txt>.

Because of the fuse-t terms, Ferrydisk builds must not be sold or bundled into commercial products
without a fuse-t commercial license.

## Trademarks

NTFS, Windows and OneDrive are trademarks of Microsoft Corporation. macOS and Finder are trademarks of
Apple Inc. Ferrydisk is an independent project and is not affiliated with, endorsed or sponsored by
Microsoft, Apple, Tuxera or the fuse-t authors. These names are used only to describe what the
software works with.
