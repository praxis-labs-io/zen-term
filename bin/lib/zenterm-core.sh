# zenterm-core's Rust toolchain, uniffi-bindgen and Swift bindings, shared by bin/build-zenterm-core and bin/linux-zen.
CORE_DIR="$ROOT/core"
CORE_TARGET_DIR="$CORE_DIR/target"
CORE_SWIFT="$CORE_DIR/ZenTermCore/Sources/ZenTermCore/zenterm_core.swift"
# Named by its inputs, so CI caches it on its own and a stale one is never run.
CORE_BINDGEN="$CORE_TARGET_DIR/bindgen/$(
    cd "$ROOT"
    { cat mise.toml core/Cargo.toml core/Cargo.lock
      find core/crates/zenterm-core-bindgen -type f | LC_ALL=C sort | while IFS= read -r f; do cat "$f"; done
    } | shasum -a 256 | cut -d' ' -f1
)/uniffi-bindgen"

core_need_mise() {
    command -v mise >/dev/null 2>&1 || {
        echo "✗ mise not found: install it from https://mise.jdx.dev" >&2
        exit 1
    }
}

core_toolchain() {
    core_need_mise
    export MISE_TRUSTED_CONFIG_PATHS="$ROOT/mise.toml"
    echo "▸ installing Rust from mise.toml"
    mise install --quiet rust
}

core_cargo() {
    CARGO_TARGET_DIR="$CORE_TARGET_DIR" mise exec rust -- cargo "$@" --manifest-path "$CORE_DIR/Cargo.toml" \
        --target-dir "$CORE_TARGET_DIR"
}

core_bindgen() {
    [[ -x "$CORE_BINDGEN" ]] && return
    echo "▸ building uniffi-bindgen"
    core_cargo build -p zenterm-core-bindgen --bin uniffi-bindgen
    rm -rf "$CORE_TARGET_DIR/bindgen"
    mkdir -p "$(dirname "$CORE_BINDGEN")"
    cp "$CORE_TARGET_DIR/debug/uniffi-bindgen" "$CORE_BINDGEN.partial"
    mv "$CORE_BINDGEN.partial" "$CORE_BINDGEN"
}

# Unformatted, so every host writes the same bytes whatever formatter it has.
core_generate() {
    local library="$1" out="$2"
    (
        cd "$CORE_DIR"
        CARGO_TARGET_DIR="$CORE_TARGET_DIR" mise exec rust -- "$CORE_BINDGEN" generate --no-format \
            --library "$library" --language swift --out-dir "$out"
    )
}

# Writes `generated` to `destination` only when its bytes differ, replacing a symlink to another checkout's copy.
core_install() {
    local generated="$1" destination="$2"
    mkdir -p "$(dirname "$destination")"
    cmp -s "$generated" "$destination" && return
    rm -f "$destination"
    cp "$generated" "$destination"
}
