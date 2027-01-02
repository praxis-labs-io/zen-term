# Third-party notices

`apps/macos/Sources/ZenTerm/Resources/THIRD-PARTY-NOTICES.md` lists what ZenTerm ships. Re-probe the
macOS app when `vendor/ghostty` or `core/Cargo.lock` changes. Re-probe Linux `zen` when its Swift toolchain,
static Linux SDK or `core/Cargo.lock` changes. Recheck the bundled files when a resource lands. Update the
notices before tagging.

Three rules learned the hard way:

- **Probe the linked executable, not `libghostty-internal.a`.** The archive is a bag of object
  files the linker draws from selectively: it is ~150 MB against a ~21 MB binary. The
  original audit probed the archive and still under-counted the shipped set by eight
  libraries, because it went looking for names it already expected.
- **Symbols cannot see data.** Fonts are embedded bytes with no symbols, so a symbol probe
  misses every one of them. That gap is why v0.1.0 shipped three unattributed fonts while
  the bundle contained zero `.ttf` files and looked clean.
- **Neither probe sees a plain file.** Artwork, themes, and shell integration are
  copied into the resource bundle whole, and a symbol or sfnt scan walks straight past them.
  That is how 463 iTerm2 themes and a vendored `bash-preexec.sh` shipped unattributed, and
  why section 4 runs whenever a resource lands, not only when the pin moves.

## 1. Build what you are going to probe

After a ghostty pin move, rebase `patches/ghostty-*.patch` and run
`bin/build-ghosttykit` before building the app.

```sh
swift build -c release
```

## 2. Libraries: probe the linked binary

```sh
nm -U .build/release/ZenTerm | awk '$2=="T"||$2=="t"{ $1=""; $2=""; print }' | c++filt > /tmp/defined.txt
wc -l < /tmp/defined.txt   # ~21.7k at the v1.4.0 pin

for p in google_breakpad simdutf glslang spirv_cross ImGui "hwy::" \
         FT_ onig_ png_ sentry_ wuffs inflate libintl mpack; do
    printf '%-18s %s\n' "$p" "$(grep -ci "$p" /tmp/defined.txt)"
done
```

Read the counts against the library entries in `apps/macos/Sources/ZenTerm/Resources/THIRD-PARTY-NOTICES.md`. A library that goes to
zero has left the build and its notice should go with it (`mpack` is the example: it sits in
the archive but the linker drops it, so it is deliberately absent from the notices). A new
name that appears owes a notice.

`libintl` must stay at zero. `bin/build-ghosttykit` builds ghostty with `-Di18n=false`, so
nothing references the GNU libintl it bundles on Apple platforms (Apple's libc omits it).
`SharedDeps.zig` still links the archive, but with no references the release linker dead-strips
it, so it leaves the shipped binary (the same mechanism that drops `mpack`). That keeps the app
clear of libintl's LGPL-2.1 static-linking relink obligation, which attribution alone does not
discharge. ZenTerm being MIT makes that obligation cheap to satisfy rather than impossible, but
the guard stays: i18n off is the shipped behavior either way, and a notice deleted from a build
that still links libintl is the failure mode. `bin/package-app` runs this same probe on the
linked binary and refuses to package a build where libintl survived, so a stale GhosttyKit
cannot ship the violation with the notice already deleted. A nonzero count means i18n came back
on: the flag was dropped, or ghostty started pulling libintl another way, and the obligation
returned with it.

Disabling i18n also turns off ghostty's macOS locale canonicalization, so a non-English macOS
user's child shell gets a non-canonical `LANGUAGE` (e.g. `zh-Hant-TW` rather than `zh_TW`);
`LANG` is unaffected. That is an accepted tradeoff for staying off libintl at launch.
Restoring it would mean dynamic-linking libintl or reimplementing the mapping.

C++ libraries mangle their symbols, so demangle through `c++filt` before matching or they
undercount to zero. Watch for the reverse too: a case-insensitive `gettext` grep matches
`ImGui::GetTextLineHeight`, which is not gettext.

## 3. Fonts: parse the executable for sfnt table directories

Symbols will not find these. Scan for font headers and read their name tables:

```sh
python3 - <<'EOF'
import struct
data = open(".build/release/ZenTerm", "rb").read()
seen = set()
for magic in (b"\x00\x01\x00\x00", b"OTTO", b"true", b"ttcf"):
    i = data.find(magic)
    while i >= 0:
        n = struct.unpack(">H", data[i + 4 : i + 6])[0]
        if 1 <= n <= 64:
            tables = {}
            for k in range(n):
                rec = i + 12 + k * 16
                tag = data[rec : rec + 4]
                if len(tag) == 4 and all(0x20 <= b < 0x7F for b in tag):
                    tables[tag] = struct.unpack(">II", data[rec + 8 : rec + 16])
            # 'head' rather than 'glyf'/'CFF ', or bitmap and color fonts slip through.
            if b"name" in tables and b"head" in tables:
                off, _ = tables[b"name"]
                base = i + off
                count, str_off = struct.unpack(">HH", data[base + 2 : base + 6])
                for k in range(count):
                    rec = base + 6 + k * 12
                    plat, _, _, nid, slen, soff = struct.unpack(">HHHHHH", data[rec : rec + 12])
                    if nid in (0, 1):  # copyright, family
                        s = data[base + str_off + soff :][:slen]
                        try:
                            t = s.decode("utf-16-be") if plat == 3 else s.decode("latin-1")
                        except UnicodeDecodeError:
                            continue
                        if t not in seen:
                            seen.add(t)
                            print(f"0x{i:x}  {t}")
        i = data.find(magic, i + 1)
EOF
```

At the `v1.4.0` pin this reports exactly three fonts: JetBrains Mono (variable regular and
variable italic) and Symbols Nerd Font. More than three means ghostty started embedding
something new and it needs an OFL/MIT notice.

## 4. Bundled resources: list the files

Symbols and sfnt headers both miss these, so the probe is a directory listing. Start from the
declared resource roots, because a glob over the two `Sources` folders is what lets a new one hide:

```sh
grep -n 'copy(' Package.swift   # the authority; add any root missing below
find -L apps/macos/Sources/ZenTerm/Resources apps/macos/Sources/ZenTerm/Themes core/assets \
        apps/macos/Sources/TerminalKit/Resources/ghostty-resources cli/Sources/AgentSetup/Pages -type f \
    | sed -e 's|\(ghostty-resources/ghostty/[a-z-]*\)/.*|\1/…|' | sort -u
```

`-L` is load-bearing: a worktree reaches `ghostty-resources` through a symlink, and without it
the themes and shell integration vanish from the output there. The `sed` collapses ghostty's
shell-integration and themes trees to one line each.

Every file here owes a notice unless we authored it, and so does artwork drawn in code: the
app icon is Lucide's `origami` in `apps/macos/icon/make-icon.swift` (it also ships as `Resources/origami.svg`).
Ghostty's terminfo is ghostty's own and rides its MIT entry; `bash-preexec.sh` sits inside the
same tree and does not.

`cli/Sources/AgentSetup/Pages/markdown` holds the Markdown renderer: markdown-it, Prism and Mermaid. It ships in the app,
beside each Linux `zen`, and in every page `zen page new` makes for a spec, where the app's notices file does not
reach. So that folder carries its own `THIRD-PARTY-NOTICES.md`, with the same entries word for word, and a test fails
when the two differ. Change both when one of those libraries moves.

No root is known-uncovered as of this writing. The last one was
`apps/macos/Sources/ZenTerm/Themes`.

Two things learned attributing those, worth carrying into the next resource that lands:

- **A collection is not cover for what it collects.** The iTerm2-Color-Schemes license,
  which most of those palettes reached Ghostty through, says in its own text that each
  theme's copyright stays with that theme's author. A permissive license on the bag does
  not license what is in the bag. Read the wrapper's license before leaning on it.
- **Record the gap rather than closing it with a guess.** Gruvbox publishes no license
  file and no copyright line, only an `MIT` string in `package.json`. The notice says
  exactly that. A synthesized copyright line would have read as verified and been
  something nobody upstream ever wrote.

## 5. Regenerate and diff

License texts come from the Zig packages fetched into `vendor/ghostty/zig-pkg/<hash>/`, keyed
by the hashes in `vendor/ghostty/build.zig.zon` and `vendor/ghostty/pkg/*/build.zig.zon`. Copy them verbatim: do not retype or
summarize a license. Check the copyright years moved too, not just the terms.

Section 4's resources are not there. The themes tarball ghostty pins carries no license file
at all, so take those texts from the upstream repository instead. The same goes for simdutf:
ghostty vendors its fork's amalgamation in `pkg/simdutf/vendor` without the license.

One exception to "verbatim": decode any stray HTML entities. Breakpad's vendored copy of the
APSL block carries `&apos;` where the published license has an apostrophe; a `grep -n '&[a-z]*;'`
over the result catches these, and they should read as the plain character.

## 6. Linux zen: probe both release links and their embedded data

Use the swift.org toolchain version and installed static SDK pinned by the Linux build.
Run `bin/linux-zen compile` first, which builds `libzenterm_core.a` for each arch and its bindings.
Release binaries are stripped. Keep the release link flags and ask the linker to write
a map, which lists the input sections and symbols that survived the link.

```sh
version=$(git grep -h '^SWIFT_VERSION=' -- bin/linux-zen bin/lib/linux-swift.sh | sed -n 's/^SWIFT_VERSION="\([^"]*\)"$/\1/p')
swiftly=$(command -v swiftly || echo "${SWIFTLY_HOME_DIR:-$HOME/.swiftly}/bin/swiftly")
audit=$(mktemp -d)
for arch in aarch64 x86_64; do
    build=("$swiftly" run swift build "+$version" -c release --product zen
        --swift-sdk "$arch-swift-linux-musl" --scratch-path "$audit/build"
        -Xlinker --strip-all -Xlinker "-Map=$audit/$arch.map"
        -Xlinker -L"$PWD/core/target/$arch-unknown-linux-musl/release")
    "${build[@]}" --jobs "${SWIFT_BUILD_JOBS:-4}" || break
    zen="$("${build[@]}" --show-bin-path)/zen"
    file "$zen"
    awk '$1 !~ /^0+$/ && $3 !~ /^0+$/ && /:\(/' "$audit/$arch.map" \
        | grep -Eo '[^/[:space:]]+\.a\([^)]+\)' | sort -u > "$audit/$arch.members"
    grep -E 'icudt[0-9]+_dat' "$audit/$arch.map"
    LC_ALL=C strings -a "$zen" | grep -Eo 'icudt[0-9]+[a-z]/' | sort -u
    xcrun llvm-objdump -h "$zen"
done
```

Check each `.members` list and link map against the notices, including the Rust crates in
`libzenterm_core.a`. Check archive members for
bundled libraries such as `mimalloc.o` inside `libc.a`, and check the map for SwiftPM
dependency objects and C runtime startup objects. Check the section sizes for new
embedded data. The ICU resource names come from the stripped executable's data. The
`icudt` symbol in the map gives its size.

Use the SDK artifact bundle's `sbom.spdx.json` to identify versions of its system
libraries. The SDK's `_foundation_unicode/uvernum.h` gives the ICU version. Copy license
text from the installed SDK or matching toolchain when present. The Swift toolchain ships
`usr/share/swift/LICENSE.txt`. Use the matching upstream license for other libraries,
including ICU's `LICENSE` for its bundled code and data.

## 7. Confirm the notices still open

The file is a SwiftPM resource loaded through `ZenTermResources.bundle`, so it resolves in both a dev and a
packaged build. **ZenTerm → Acknowledgements…** (under About) opens it in its own themed,
scrollable window (the markdown scaffolding is stripped by `Acknowledgements.plainText`; the
license bodies pass through verbatim). Separately, **About zen-term** shows the version:

- [ ] `bin/run`, then **ZenTerm → Acknowledgements…**. The window opens, themed from
      `Theme.current` (background and text follow the active theme, not the system appearance),
      and scrolls the full notices. Reopening it refocuses the same window rather than stacking
      a second. This is the dev path, resolving out of `.build`.
- [ ] **ZenTerm → About ZenTerm** reads `AppVersion.current`, not a blank version.
- [ ] `bin/package-app`, then the same two menu items on the packaged app. Acknowledgements
      resolves out of the app's resource bundle, About reads the tag stamp (e.g.
      `0.1.0+6 (133)`), and `ls "$HOME/Applications/ZenTerm Dev.app/Contents/Resources/THIRD-PARTY-NOTICES.md"`
      confirms the plainly-visible top-level copy is there too (bare `bin/package-app`
      builds the dev variant).
