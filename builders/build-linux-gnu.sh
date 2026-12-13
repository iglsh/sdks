#!/usr/bin/env bash
# build-linux-gnu.sh <target> [out_dir]
# Builds/extracts a lightweight Linux glibc sysroot for cross-linking
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/../scripts/common.sh"

TARGET="${1:-x86_64-unknown-linux-gnu}"
OUT_DIR="${2:-dist}"
mkdir -p "$OUT_DIR"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

SYSROOT="$WORK/sysroot"
mkdir -p "$SYSROOT/usr/lib" "$SYSROOT/usr/include" "$SYSROOT/lib"

case "$TARGET" in
    x86_64-unknown-linux-gnu) GNU_TRIPLE=x86_64-linux-gnu ;;
    i686-unknown-linux-gnu) GNU_TRIPLE=i686-linux-gnu ;;
    aarch64-unknown-linux-gnu) GNU_TRIPLE=aarch64-linux-gnu ;;
    armv7-unknown-linux-gnueabihf) GNU_TRIPLE=arm-linux-gnueabihf ;;
    arm-unknown-linux-gnueabi) GNU_TRIPLE=arm-linux-gnueabi ;;
    riscv64gc-unknown-linux-gnu) GNU_TRIPLE=riscv64-linux-gnu ;;
    powerpc64le-unknown-linux-gnu) GNU_TRIPLE=powerpc64le-linux-gnu ;;
    powerpc64-unknown-linux-gnu) GNU_TRIPLE=powerpc64-linux-gnu ;;
    powerpc-unknown-linux-gnu) GNU_TRIPLE=powerpc-linux-gnu ;;
    s390x-unknown-linux-gnu) GNU_TRIPLE=s390x-linux-gnu ;;
    sparc64-unknown-linux-gnu) GNU_TRIPLE=sparc64-linux-gnu ;;
    loongarch64-unknown-linux-gnu) GNU_TRIPLE=loongarch64-linux-gnu ;;
    *) log_err "Unknown Linux GNU target: $TARGET" ;;
esac

log "Building SDK for $TARGET ($GNU_TRIPLE)..."
if [ "$GNU_TRIPLE" = "x86_64-linux-gnu" ]; then
    apt_install g++-13 libc6-dev linux-libc-dev
    CXX=g++-13
else
    apt_install "g++-13-$GNU_TRIPLE"
    CXX="$GNU_TRIPLE-g++-13"
fi
GCC_LIB="$(dirname "$(realpath "$("$CXX" -print-libgcc-file-name)")")"
GCC_VERSION="$("$CXX" -dumpversion)"
CXX_DEST="$SYSROOT/usr/include/c++/$GCC_VERSION"
mkdir -p "$CXX_DEST/$GNU_TRIPLE"

if [ "$GNU_TRIPLE" = "x86_64-linux-gnu" ]; then
    # Native paths also contain unrelated runner software. Copy only glibc
    # and kernel package files, then resolve GCC runtimes through the compiler.
    for package in libc6 libc6-dev linux-libc-dev; do
        while IFS= read -r path; do
            [ -f "$path" ] || continue
            case "$path" in
                /usr/include/"$GNU_TRIPLE"/*)
                    relative="${path#/usr/include/$GNU_TRIPLE/}"
                    dest="$SYSROOT/usr/include/$relative"
                    ;;
                /usr/include/*)
                    dest="$SYSROOT$path"
                    ;;
                /lib/"$GNU_TRIPLE"/*|/usr/lib/"$GNU_TRIPLE"/*)
                    dest="$SYSROOT/usr/lib/${path##*/}"
                    ;;
                *) continue ;;
            esac
            mkdir -p "$(dirname "$dest")"
            cp -L "$path" "$dest"
        done < <(dpkg-query -L "$package")
    done
else
    CRT="$("$CXX" -print-file-name=crt1.o)"
    [ -f "$CRT" ] || log_err "$TARGET toolchain lacks crt1.o"
    TARGET_ROOT="$(dirname "$(dirname "$(realpath "$CRT")")")"
    cp -a "$TARGET_ROOT/include/." "$SYSROOT/usr/include/"
    cp -a "$TARGET_ROOT/lib/." "$SYSROOT/usr/lib/"
    # Flatten the loader as a real file. An alias in lib64 can point back
    # to lib, so copying the alias verbatim can replace the loader with a loop.
    for loader in "$TARGET_ROOT"/lib/ld*.so.* "$TARGET_ROOT"/lib64/ld*.so.*; do
        [ -f "$loader" ] || continue
        cp -L --remove-destination "$loader" "$SYSROOT/usr/lib/${loader##*/}"
    done
fi

# Use the compiler's own include search paths for the exact C++ ABI.
while IFS= read -r path; do
    case "$path" in
        */backward) cp -a "$path" "$CXX_DEST/" ;;
        *)
            if [ -f "$path/bits/c++config.h" ]; then
                cp -a "$path/." "$CXX_DEST/$GNU_TRIPLE/"
            elif [ -f "$path/vector" ]; then
                cp -a "$path/." "$CXX_DEST/"
            fi
            ;;
    esac
done < <("$CXX" -E -x c++ -v - </dev/null 2>&1 |
    sed -n '/^#include <...> search starts here:/,/^End of search list\./s/^ //p')

for lib in libstdc++.a libstdc++.so libstdc++.so.6 libsupc++.a libgcc.a \
    libgcc_eh.a libgcc_s.so libgcc_s.so.1 libatomic.a libatomic.so libatomic.so.1 \
    libgomp.a libgomp.so libgomp.so.1; do
    source="$("$CXX" -print-file-name="$lib")"
    [ -f "$source" ] || log_err "$TARGET toolchain lacks $lib"
    cp -L --remove-destination "$source" "$SYSROOT/usr/lib/$lib"
done
cp -a "$GCC_LIB"/crtbegin*.o "$GCC_LIB"/crtend*.o "$SYSROOT/usr/lib/"

# Ensure standard symlinks exist
(
cd "$SYSROOT"
if [ ! -e "lib64" ] && [ -d "usr/lib" ]; then
    ln -s usr/lib lib64 2>/dev/null || true
fi
if [ ! -e "lib" ] && [ -d "usr/lib" ]; then
    ln -s usr/lib lib 2>/dev/null || true
fi
# The directory is created above, so the missing-path check alone leaves an
# empty lib/ and QEMU cannot find /lib/ld-linux-*.so.*.
if [ -d lib ] && [ ! -L lib ] && rmdir lib 2>/dev/null; then
    ln -s usr/lib lib
fi

)

# Fix absolute symlinks in sysroot (e.g., libc.so pointing to /lib/...)
find "$SYSROOT" -type l | while read -r symlink; do
    target="$(readlink "$symlink")"
    if [[ "$target" == /* ]]; then
        # Check if relative target exists inside sysroot
        rel_target="$SYSROOT$target"
        if [ -e "$rel_target" ]; then
            ln -sf "$(basename "$target")" "$symlink"
        fi
    fi
done

clean_sysroot "$SYSROOT"

# Native glibc linker scripts can name /usr/lib/<multiarch>/libm.so.6.
# The shared cleanup removes /usr/lib; strip the remaining multiarch prefix.
for script in libc.so libm.so; do
    if file "$SYSROOT/usr/lib/$script" | grep -q 'ASCII text'; then
        sed -i "s|$GNU_TRIPLE/||g" "$SYSROOT/usr/lib/$script"
    fi
done

# Some SPARC cross libc-dev packages omit the dynamic loader from libc.so's
# linker group. Rust's TLS support references __tls_get_addr from that loader,
# so include it explicitly just as native glibc linker scripts do.
if [ "$TARGET" = "sparc64-unknown-linux-gnu" ]; then
    loader="/usr/$GNU_TRIPLE/lib64/ld-linux.so.2"
    if [ -f "$loader" ]; then
        cp -L --remove-destination "$loader" "$SYSROOT/usr/lib/ld-linux.so.2"
    fi
    if [ ! -f "$SYSROOT/usr/lib/ld-linux.so.2" ]; then
        log_err "the SPARC64 sysroot is missing its glibc dynamic loader"
    fi
fi
if [ "$TARGET" = "sparc64-unknown-linux-gnu" ] && \
   [ -f "$SYSROOT/usr/lib/libc.so" ] && \
   ! grep -q 'ld-linux.so.2' "$SYSROOT/usr/lib/libc.so"; then
    sed -i 's| )$| AS_NEEDED ( ld-linux.so.2 ) )|' "$SYSROOT/usr/lib/libc.so"
fi

for required in usr/include/stdio.h usr/lib/crt1.o usr/lib/libc.so \
    usr/lib/libc.a usr/lib/libstdc++.a usr/lib/libgcc_s.so.1; do
    test -s "$SYSROOT/$required" || log_err "$TARGET SDK lacks $required"
done
test -s "$CXX_DEST/$GNU_TRIPLE/bits/c++config.h" || log_err "$TARGET SDK lacks C++ target headers"

cat > "$WORK/sdk-probe.cpp" <<'EOF'
#include <string>
int main() { return std::string("sdk").size() != 3; }
EOF
"$CXX" --sysroot="$SYSROOT" -nostdinc++ -isystem "$CXX_DEST" \
    -isystem "$CXX_DEST/$GNU_TRIPLE" -isystem "$SYSROOT/usr/include" \
    -c "$WORK/sdk-probe.cpp" -o "$WORK/sdk-probe.o"
LD="$("$CXX" -print-prog-name=ld)"
"$LD" --sysroot="$SYSROOT" -o "$WORK/sdk-probe" -L"$SYSROOT/usr/lib" \
    -L"$SYSROOT/lib" -rpath-link "$SYSROOT/usr/lib" "$SYSROOT/usr/lib/crt1.o" \
    "$SYSROOT/usr/lib/crti.o" "$SYSROOT/usr/lib/crtbegin.o" "$WORK/sdk-probe.o" \
    -lstdc++ -lm -lgcc_s -lc "$SYSROOT/usr/lib/crtend.o" "$SYSROOT/usr/lib/crtn.o"

pack_tarball "$SYSROOT" "$OUT_DIR/${TARGET}.tar.xz"
