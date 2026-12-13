#!/usr/bin/env bash
# build-windows-msvc.sh <target> [out_dir]
# Packages MSVC CRT & Windows SDK stubs for MSVC cross-linking via hyprlnk
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/../scripts/common.sh"

TARGET="${1:-x86_64-pc-windows-msvc}"
OUT_DIR="${2:-dist}"
mkdir -p "$OUT_DIR"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

SYSROOT="$WORK/sysroot"
mkdir -p "$SYSROOT/lib" "$SYSROOT/include" "$SYSROOT/ucrt" "$SYSROOT/um"

case "$TARGET" in
    x86_64-pc-windows-msvc)
        ARCH_DIR="x64"
        XWIN_ARCH="x86_64"
        ;;
    aarch64-pc-windows-msvc)
        ARCH_DIR="arm64"
        XWIN_ARCH="aarch64"
        ;;
    i686-pc-windows-msvc)
        ARCH_DIR="x86"
        XWIN_ARCH="x86"
        ;;
    *)
        log_err "Unknown Windows MSVC target: $TARGET"
        ;;
esac

log "Packaging Windows MSVC SDK for $TARGET ($ARCH_DIR)..."

if ! command -v xwin >/dev/null 2>&1; then
    log "Installing xwin..."
    cargo install --locked xwin
fi
log "Running xwin splat for $XWIN_ARCH..."
xwin --accept-license --arch "$XWIN_ARCH" splat --output "$SYSROOT"

for required in crt/include/vcruntime.h sdk/include/ucrt/stdio.h; do
    test -s "$SYSROOT/$required" || log_err "$TARGET SDK lacks $required"
done
for required in kernel32.lib ucrt.lib libcmt.lib; do
    if ! find "$SYSROOT" -type f -iname "$required" -print -quit | grep -q .; then
        log_err "$TARGET SDK lacks $required"
    fi
done

clean_sysroot "$SYSROOT"
pack_tarball "$SYSROOT" "$OUT_DIR/${TARGET}.tar.xz"
