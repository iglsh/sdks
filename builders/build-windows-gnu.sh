#!/usr/bin/env bash
# build-windows-gnu.sh <target> [out_dir]
# Packages MinGW-w64 CRT and import libraries for Windows GNU targets
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/../scripts/common.sh"

TARGET="${1:-x86_64-pc-windows-gnu}"
OUT_DIR="${2:-dist}"
mkdir -p "$OUT_DIR"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

SYSROOT="$WORK/sysroot"
mkdir -p "$SYSROOT/usr/lib" "$SYSROOT/usr/include"

case "$TARGET" in
    x86_64-pc-windows-gnu)
        MINGW_TRIPLE="x86_64-w64-mingw32"
        PACKAGES="mingw-w64-x86-64-dev g++-mingw-w64-x86-64"
        ;;
    i686-pc-windows-gnu)
        MINGW_TRIPLE="i686-w64-mingw32"
        PACKAGES="mingw-w64-i686-dev g++-mingw-w64-i686"
        ;;
    aarch64-pc-windows-gnullvm)
        log "Downloading llvm-mingw sysroot for ARM64 Windows..."
        LLVM_MINGW_URL="https://github.com/mstorsjo/llvm-mingw/releases/download/20260616/llvm-mingw-20260616-ucrt-ubuntu-22.04-x86_64.tar.xz"
        fetch "$LLVM_MINGW_URL" "$WORK/llvm-mingw.tar.xz"
        tar -xf "$WORK/llvm-mingw.tar.xz" -C "$WORK"
        LLVM_ROOT="$(find "$WORK" -maxdepth 1 -type d -name "llvm-mingw*")"
        if [ -d "$LLVM_ROOT/aarch64-w64-mingw32" ]; then
            cp -a "$LLVM_ROOT/aarch64-w64-mingw32/include/." "$SYSROOT/usr/include/"
            cp -a "$LLVM_ROOT/aarch64-w64-mingw32/lib/." "$SYSROOT/usr/lib/"
        fi
        # Rust gnullvm toolchain links with -lgcc and -lgcc_eh; llvm-mingw uses libunwind
        if [ -f "$SYSROOT/usr/lib/libunwind.a" ]; then
            ln -sf libunwind.a "$SYSROOT/usr/lib/libgcc.a"
            ln -sf libunwind.a "$SYSROOT/usr/lib/libgcc_eh.a"
            ln -sf libunwind.a "$SYSROOT/usr/lib/libgcc_s.a"
        fi
        clean_sysroot "$SYSROOT"
        pack_tarball "$SYSROOT" "$OUT_DIR/${TARGET}.tar.xz"
        exit 0
        ;;
    x86_64-pc-windows-gnullvm)
        log "Downloading llvm-mingw sysroot for x86_64 Windows..."
        LLVM_MINGW_URL="https://github.com/mstorsjo/llvm-mingw/releases/download/20260616/llvm-mingw-20260616-ucrt-ubuntu-22.04-x86_64.tar.xz"
        fetch "$LLVM_MINGW_URL" "$WORK/llvm-mingw.tar.xz"
        tar -xf "$WORK/llvm-mingw.tar.xz" -C "$WORK"
        LLVM_ROOT="$(find "$WORK" -maxdepth 1 -type d -name "llvm-mingw*")"
        if [ -d "$LLVM_ROOT/x86_64-w64-mingw32" ]; then
            cp -a "$LLVM_ROOT/x86_64-w64-mingw32/include/." "$SYSROOT/usr/include/"
            cp -a "$LLVM_ROOT/x86_64-w64-mingw32/lib/." "$SYSROOT/usr/lib/"
        fi
        if [ -f "$SYSROOT/usr/lib/libunwind.a" ]; then
            ln -sf libunwind.a "$SYSROOT/usr/lib/libgcc.a"
            ln -sf libunwind.a "$SYSROOT/usr/lib/libgcc_eh.a"
            ln -sf libunwind.a "$SYSROOT/usr/lib/libgcc_s.a"
        fi
        clean_sysroot "$SYSROOT"
        pack_tarball "$SYSROOT" "$OUT_DIR/${TARGET}.tar.xz"
        exit 0
        ;;
    *)
        log_err "Unknown Windows GNU target: $TARGET"
        ;;
esac

log "Packaging Windows MinGW SDK for $TARGET ($MINGW_TRIPLE)..."

apt_install $PACKAGES

if [ -d "/usr/$MINGW_TRIPLE" ]; then
    # Debian shares most headers via ../../share/mingw-w64/include symlinks.
    # Dereference them so the standalone SDK does not point outside its tree.
    cp -aL /usr/"$MINGW_TRIPLE"/include/. "$SYSROOT/usr/include/"
    cp -a /usr/"$MINGW_TRIPLE"/lib/. "$SYSROOT/usr/lib/" 2>/dev/null || true
fi
if [ ! -f "$SYSROOT/usr/include/stdlib.h" ] ||
   [ ! -f "$SYSROOT/usr/include/windows.h" ]; then
    log_err "the Windows GNU sysroot is missing MinGW-w64 development headers"
fi

# Copy POSIX threads runtime if present
for gcc_dir in /usr/lib/gcc/"$MINGW_TRIPLE"/*-posix; do
    if [ -d "$gcc_dir" ]; then
        cp -a "$gcc_dir"/*.a "$SYSROOT/usr/lib/" 2>/dev/null || true
        cp -a "$gcc_dir"/*.o "$SYSROOT/usr/lib/" 2>/dev/null || true
    fi
done

clean_sysroot "$SYSROOT"
pack_tarball "$SYSROOT" "$OUT_DIR/${TARGET}.tar.xz"
