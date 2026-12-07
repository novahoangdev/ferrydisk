#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 Ferrydisk contributors
# One-time system setup for Ferrydisk. Runs as root (the app asks for the admin
# password once through the standard macOS prompt).
#
#   install-system.sh install <user name> [fuse-t.pkg]
#   install-system.sh uninstall
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin

HERE="$(cd "$(dirname "$0")" && pwd)"
DEST=/usr/local/libexec/ferrydisk
SUDOERS=/etc/sudoers.d/ferrydisk
FUSET_TEAM="6DY7Z4SVDZ"   # Developer ID of the fuse-t installer

die() { echo "$*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || die "must run as root"

case "${1:-}" in
  install)
    user="${2:-}"
    pkg="${3:-}"
    [[ "$user" =~ ^[A-Za-z0-9._-]+$ ]] || die "bad user name"
    id -u "$user" >/dev/null 2>&1 || die "unknown user"

    if [ -n "$pkg" ]; then
      sig="$(pkgutil --check-signature "$pkg")" || die "fuse-t installer is not signed"
      grep -q "Developer ID Installer: .*($FUSET_TEAM)" <<<"$sig" || die "fuse-t installer has an unexpected signer"
      installer -pkg "$pkg" -target / >/dev/null
    fi

    # pre-release builds used another name; drop their helper and sudoers rule
    rm -f /etc/sudoers.d/ntfs-bridge
    rm -rf /usr/local/libexec/ntfs-bridge

    install -d -o root -g wheel -m 755 "$DEST"
    install -o root -g wheel -m 755 "$HERE/ferrydisk-helper" "$DEST/ferrydisk-helper"

    tmp="$(mktemp)"
    trap 'rm -f "$tmp"' EXIT
    printf '%s ALL=(root) NOPASSWD: %s/ferrydisk-helper\n' "$user" "$DEST" >"$tmp"
    visudo -cqf "$tmp" || die "sudoers rule failed validation"
    install -d -o root -g wheel -m 755 /etc/sudoers.d
    install -o root -g wheel -m 440 "$tmp" "$SUDOERS"
    echo ok
    ;;
  uninstall)
    rm -f "$SUDOERS"
    rm -rf "$DEST"
    echo ok
    ;;
  *)
    die "usage: install-system.sh install <user> [pkg] | uninstall"
    ;;
esac
