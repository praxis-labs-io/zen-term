#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
build="$1"
source_tree="$build/ghostty-source"
prefix="$build/ghostty-prefix"
spike_pin=83fb95624b0439ee660c2679b43b38c8b63769cd
pin="$(git -C "$root" rev-parse HEAD:vendor/ghostty)"
if [[ "$pin" != "$spike_pin" ]]; then
    echo "Expected the spike's Ghostty pin $spike_pin, found $pin in HEAD:vendor/ghostty" >&2
    exit 1
fi
url="$(git config --file "$root/.gitmodules" --get submodule.vendor/ghostty.url)"

zig_version=0.17.0
zig_release="zig-x86_64-linux-$zig_version"
zig_sha256=1cbe9df9f27e6b78d14ccbca43b6703a404ef79ef1c463de901d7f088d4e2026
zig="$build/tools/$zig_release/zig"
if [[ ! -x "$zig" ]]; then
    mkdir -p "$build/tools"
    (
        download="$(mktemp -d "$build/tools/zig-download.XXXXXX")"
        trap 'rm -rf -- "$download"' EXIT
        curl --fail --silent --show-error --location \
            "https://ziglang.org/download/$zig_version/$zig_release.tar.xz" -o "$download/zig.tar.xz"
        printf '%s  %s\n' "$zig_sha256" "$download/zig.tar.xz" | sha256sum --check
        tar -xJf "$download/zig.tar.xz" -C "$download"
        mv "$download/$zig_release" "$build/tools/"
    )
fi
actual_zig_version="$("$zig" version)"
if [[ "$actual_zig_version" != "$zig_version" ]]; then
    echo "Expected Zig $zig_version, found $actual_zig_version at $zig" >&2
    exit 1
fi

if [[ ! -d "$source_tree/.git" ]]; then
    git init --quiet "$source_tree"
fi
if [[ -n "$(git -C "$source_tree" status --porcelain)" ]]; then
    echo "Ghostty build checkout is dirty: use a fresh CMake build directory" >&2
    exit 1
fi
if ! git -C "$source_tree" cat-file -e "$pin^{commit}" 2>/dev/null; then
    git -C "$source_tree" fetch --depth=1 --no-tags "$url" "$pin"
fi
if [[ "$(git -C "$source_tree" rev-parse --verify HEAD 2>/dev/null || true)" != "$pin" ]]; then
    git -C "$source_tree" checkout --quiet --detach "$pin"
fi

source "$root/bin/lib/ghostty-patches.sh"
apply_ghostty_patches "$source_tree"

spike_patch="$root/spikes/linux-ghostty/linux-embedded-frame.patch"
printf '▸ applying %s\n' "$(basename "$spike_patch")"
git -C "$source_tree" apply "$spike_patch"
# Reverse the spike patch before the carried patches in the existing EXIT trap.
GHOSTTY_PATCHES+=("$spike_patch")

printf 'Building Ghostty %s with Zig %s\n' "$pin" "$zig_version"
cd "$source_tree"
ZIG_GLOBAL_CACHE_DIR="$build/zig-global-cache" ZIG_LOCAL_CACHE_DIR="$build/zig-local-cache" \
    "$zig" build -j4 --prefix "$prefix" \
    -Dapp-runtime=none -Demit-macos-app=false -Di18n=false -Doptimize=ReleaseFast

# The installed filename differs from the ELF SONAME used by the loader.
ln -sfn ghostty-internal.so "$prefix/lib/libghostty.so"
