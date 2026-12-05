# Sourced by the scripts that build a ghostty: applies patches/ghostty-*.patch to one checkout of the pin.

GHOSTTY_PATCHES_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

# Applies every carried patch to the ghostty checkout at $1 and reverses them when the calling script exits,
# so the checkout stays at its pin. A patch that no longer applies stops the script.
apply_ghostty_patches() {
    GHOSTTY_PATCHED_TREE="$1"
    shopt -s nullglob
    GHOSTTY_PATCHES=("$GHOSTTY_PATCHES_ROOT"/patches/ghostty-*.patch)
    shopt -u nullglob
    trap unapply_ghostty_patches EXIT
    local patch
    for patch in ${GHOSTTY_PATCHES[@]+"${GHOSTTY_PATCHES[@]}"}; do
        if git -C "$GHOSTTY_PATCHED_TREE" apply --reverse --check "$patch" 2>/dev/null; then
            git -C "$GHOSTTY_PATCHED_TREE" apply --reverse "$patch"
        fi
        if ! git -C "$GHOSTTY_PATCHED_TREE" apply --check "$patch"; then
            echo "✗ $(basename "$patch") no longer applies to the ghostty pin; rebase it onto the pin" >&2
            exit 1
        fi
        echo "▸ applying $(basename "$patch")"
        git -C "$GHOSTTY_PATCHED_TREE" apply "$patch"
    done
}

unapply_ghostty_patches() {
    local i
    for (( i=${#GHOSTTY_PATCHES[@]}-1; i>=0; i-- )); do
        git -C "$GHOSTTY_PATCHED_TREE" apply --reverse "${GHOSTTY_PATCHES[$i]}" 2>/dev/null || true
    done
}
