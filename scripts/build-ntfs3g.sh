#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 Ferrydisk contributors
# Builds a self-contained ntfs-3g (+ ntfsfix) statically linked against fuse-t.
# Output: build/engine/{ntfs-3g,ntfsfix}
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FUSET_VER="${FUSET_VER:-1.2.9}"
WORK="$ROOT/build/work"
SDK="$WORK/fuse-t-sdk"
OUT="$ROOT/build/engine"
mkdir -p "$WORK" "$OUT"

# 1. fuse-t SDK (headers + static lib) from the official signed installer
if [ ! -f "$SDK/lib/libfuse-t.a" ]; then
  echo "==> Fetching fuse-t $FUSET_VER SDK"
  curl -fsSL -o "$WORK/fuse-t.pkg" \
    "https://github.com/macos-fuse-t/fuse-t/releases/download/$FUSET_VER/fuse-t-macos-installer-$FUSET_VER.pkg"
  pkgutil --check-signature "$WORK/fuse-t.pkg" | grep -q "signed by a developer certificate issued by Apple"
  rm -rf "$WORK/fuse-t-x"
  pkgutil --expand-full "$WORK/fuse-t.pkg" "$WORK/fuse-t-x"
  P="$WORK/fuse-t-x/fuse-t-core.pkg/Payload/Library/Application Support/fuse-t"
  mkdir -p "$SDK/lib" "$SDK/include" "$SDK/pkgconfig"
  cp -R "$P/include/fuse" "$SDK/include/fuse"
  cp "$P/lib/libfuse-t-$FUSET_VER.a" "$SDK/lib/libfuse-t.a"
  cat > "$SDK/pkgconfig/fuse.pc" <<PC
prefix=$SDK
libdir=\${prefix}/lib
includedir=\${prefix}/include/fuse
Name: fuse
Description: fuse-t (static)
Version: 2.9.9
Libs: \${libdir}/libfuse-t.a -liconv -framework CoreFoundation -framework DiskArbitration
Cflags: -I\${includedir} -D_FILE_OFFSET_BITS=64
PC
fi

# 2. ntfs-3g
SRC="$ROOT/vendor/ntfs-3g"
# Pinned so every build uses the exact source published here (GPL).
NTFS3G_REPO="https://github.com/macos-fuse-t/ntfs-3g"
NTFS3G_COMMIT="f0e5cb0274e30334dd03aefb4fd5a14c239e6756"
if [ ! -d "$SRC/.git" ]; then
  git clone -q "$NTFS3G_REPO" "$SRC"
fi
git -C "$SRC" fetch -q origin "$NTFS3G_COMMIT" 2>/dev/null || true
git -C "$SRC" -c advice.detachedHead=false checkout -q "$NTFS3G_COMMIT"
export PKG_CONFIG_PATH="$SDK/pkgconfig"
# NLS is off; shadow any stray /usr/local/include/libintl.h (it renames setlocale)
mkdir -p "$WORK/stub-include"
echo '#include <locale.h>' > "$WORK/stub-include/libintl.h"

# Build once per architecture (libfuse-t.a is universal), then merge with lipo.
ARCHS="${ARCHS:-arm64 x86_64}"
for ARCH in $ARCHS; do
  echo "==> Building ntfs-3g for $ARCH"
  B="$WORK/ntfs-3g-build-$ARCH"
  rm -rf "$B"; mkdir -p "$B"; git -C "$SRC" archive HEAD | tar -x -C "$B"
  (
    cd "$B"
    for p in "$ROOT"/patches/*.patch; do patch -s -p1 < "$p"; done
    # crypto is disabled; stub the libgcrypt autoconf macro so autogen works without libgcrypt
    mkdir -p m4
    echo 'AC_DEFUN([AM_PATH_LIBGCRYPT],[$3])' > m4/libgcrypt-stub.m4
    export CC="clang -arch $ARCH"
    export CPPFLAGS="-I$WORK/stub-include"
    export CFLAGS="-O2 -mmacosx-version-min=13.0"
    export LDFLAGS="-mmacosx-version-min=13.0"
    HOST="$ARCH-apple-darwin"; [ "$ARCH" = arm64 ] && HOST="aarch64-apple-darwin"
    ./autogen.sh >"$WORK/autogen-$ARCH.log" 2>&1 || { tail -20 "$WORK/autogen-$ARCH.log"; exit 1; }
    ./configure --quiet --host="$HOST" --with-fuse=external --disable-shared --enable-static \
      --disable-crypto --disable-nls --disable-mtab --disable-ldconfig \
      --prefix="$WORK/prefix" >"$WORK/configure-$ARCH.log" 2>&1 || { tail -30 "$WORK/configure-$ARCH.log"; exit 1; }
    # the fuse-t fork hardcodes /usr/local paths in src/Makefile.am; point it at our static SDK
    make -j"$(sysctl -n hw.ncpu)" \
      FUSE_CFLAGS="-I$SDK/include/fuse -D_FILE_OFFSET_BITS=64" \
      FUSE_LIBS="$SDK/lib/libfuse-t.a -liconv -framework CoreFoundation -framework DiskArbitration" \
      >"$WORK/make-$ARCH.log" 2>&1 || { grep -m20 -i error "$WORK/make-$ARCH.log"; exit 1; }
  )
done

# Merge the per-arch binaries into universal ones.
rm -f "$OUT/ntfs-3g" "$OUT/ntfsfix"
for BIN in src/ntfs-3g ntfsprogs/ntfsfix; do
  PARTS=()
  for ARCH in $ARCHS; do
    F="$WORK/ntfs-3g-build-$ARCH/$BIN"
    [ -f "$F" ] && PARTS+=("$F")
  done
  [ ${#PARTS[@]} -gt 0 ] && lipo -create "${PARTS[@]}" -output "$OUT/$(basename "$BIN")"
done
strip -x "$OUT"/* || true
echo "==> Built:"; ls -la "$OUT"; lipo -info "$OUT"/*; otool -L "$OUT/ntfs-3g"
