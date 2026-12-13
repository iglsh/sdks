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
        cp -a "$LLVM_ROOT/aarch64-w64-mingw32/include/." "$SYSROOT/usr/include/"
        cp -a "$LLVM_ROOT/aarch64-w64-mingw32/lib/." "$SYSROOT/usr/lib/"
        for required in libunwind.a libkernel32.a libucrt.a; do
            test -s "$SYSROOT/usr/lib/$required" || log_err "$TARGET SDK lacks $required"
        done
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
        cp -a "$LLVM_ROOT/x86_64-w64-mingw32/include/." "$SYSROOT/usr/include/"
        cp -a "$LLVM_ROOT/x86_64-w64-mingw32/lib/." "$SYSROOT/usr/lib/"
        for required in libunwind.a libkernel32.a libucrt.a; do
            test -s "$SYSROOT/usr/lib/$required" || log_err "$TARGET SDK lacks $required"
        done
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

# Resolve one GCC variant rather than mixing runtimes from multiple installs.
CXX="$MINGW_TRIPLE-g++-posix"
GCC_LIB="$(dirname "$(realpath "$("$CXX" -print-libgcc-file-name)")")"
GCC_VERSION="$("$CXX" -dumpversion)"
CXX_DEST="$SYSROOT/usr/include/c++/$GCC_VERSION"
mkdir -p "$CXX_DEST"
cp -a "$GCC_LIB/include/c++/." "$CXX_DEST/"
for lib in libstdc++.a libsupc++.a libgcc.a libgcc_eh.a libwinpthread.a; do
    source="$("$CXX" -print-file-name="$lib")"
    [ -s "$source" ] || log_err "$TARGET toolchain lacks $lib"
    cp -L --remove-destination "$source" "$SYSROOT/usr/lib/$lib"
done
cp -a "$GCC_LIB"/*.o "$SYSROOT/usr/lib/"
for required in crt2.o libkernel32.a libmsvcrt.a; do
    test -s "$SYSROOT/usr/lib/$required" || log_err "$TARGET SDK lacks $required"
done

clean_sysroot "$SYSROOT"
pack_tarball "$SYSROOT" "$OUT_DIR/${TARGET}.tar.xz"
