# Lucide

The Linux chrome's icons in `icons/` are Lucide glyphs at stroke width 1.75, outlined into filled paths at build time and compiled into the binary with this notice:

| Icon | Lucide glyph |
| --- | --- |
| `zen-bot-symbolic` | `bot` |
| `zen-close-symbolic` | `x` |
| `zen-command-symbolic` | `command` |
| `zen-dock-symbolic` | `picture-in-picture` |
| `zen-drawer-bottom-symbolic` | `panel-bottom` |
| `zen-drawer-right-symbolic` | `panel-right` |
| `zen-float-symbolic` | `picture-in-picture-2` |
| `zen-folder-symbolic` | `folder` |
| `zen-hide-symbolic` | `minus` |
| `zen-key-alt-symbolic` | `option` |
| `zen-key-ctrl-symbolic` | `chevron-up` |
| `zen-key-down-symbolic` | `arrow-down` |
| `zen-key-end-symbolic` | `arrow-down-right` |
| `zen-key-enter-symbolic` | `corner-down-left` |
| `zen-key-escape-symbolic` | `circle-arrow-out-up-left` |
| `zen-key-home-symbolic` | `arrow-up-left` |
| `zen-key-left-symbolic` | `arrow-left` |
| `zen-key-page-down-symbolic` | `chevrons-down` |
| `zen-key-page-up-symbolic` | `chevrons-up` |
| `zen-key-right-symbolic` | `arrow-right` |
| `zen-key-shift-symbolic` | `arrow-big-up` |
| `zen-key-tab-symbolic` | `arrow-right-to-line` |
| `zen-key-up-symbolic` | `arrow-up` |
| `zen-machine-briefcase-symbolic` | `briefcase` |
| `zen-machine-desktop-symbolic` | `monitor` |
| `zen-machine-display-symbolic` | `tv-minimal` |
| `zen-machine-house-symbolic` | `house` |
| `zen-machine-laptop-symbolic` | `laptop` |
| `zen-machine-mini-symbolic` | `hard-drive` |
| `zen-machine-network-symbolic` | `network` |
| `zen-machine-server-symbolic` | `server` |
| `zen-machines-all-symbolic` | `layout-grid` |
| `zen-maximize-symbolic` | `maximize-2` |
| `zen-notice-ask-symbolic` | `bell` |
| `zen-notice-destructive-symbolic` | `octagon-x` |
| `zen-notice-info-symbolic` | `info` |
| `zen-notice-positive-symbolic` | `circle-check` |
| `zen-notice-warning-symbolic` | `triangle-alert` |
| `zen-plus-symbolic` | `plus` |
| `zen-search-symbolic` | `search` |
| `zen-settings-symbolic` | `settings` |
| `zen-sidebar-symbolic` | `panel-left`, formerly `sidebar` |
| `zen-split-down-symbolic` | `rows-2` |
| `zen-split-right-symbolic` | `columns-2`, formerly `columns` |
| `zen-symbol-activity-symbolic` | `activity` |
| `zen-symbol-archive-symbolic` | `archive` |
| `zen-symbol-atom-symbolic` | `atom` |
| `zen-symbol-audio-waveform-symbolic` | `audio-waveform` |
| `zen-symbol-box-symbolic` | `box` |
| `zen-symbol-braces-symbolic` | `braces` |
| `zen-symbol-brain-symbolic` | `brain` |
| `zen-symbol-bug-symbolic` | `bug` |
| `zen-symbol-chart-column-symbolic` | `chart-column` |
| `zen-symbol-chart-line-symbolic` | `chart-line` |
| `zen-symbol-clipboard-list-symbolic` | `clipboard-list` |
| `zen-symbol-cloud-symbolic` | `cloud` |
| `zen-symbol-code-symbolic` | `code` |
| `zen-symbol-columns-3-symbolic` | `columns-3` |
| `zen-symbol-copy-symbolic` | `copy` |
| `zen-symbol-cpu-symbolic` | `cpu` |
| `zen-symbol-database-symbolic` | `database` |
| `zen-symbol-diff-symbolic` | `diff` |
| `zen-symbol-file-text-symbolic` | `file-text` |
| `zen-symbol-flag-symbolic` | `flag` |
| `zen-symbol-flame-symbolic` | `flame` |
| `zen-symbol-flask-conical-symbolic` | `flask-conical` |
| `zen-symbol-folder-cog-symbolic` | `folder-cog` |
| `zen-symbol-gauge-symbolic` | `gauge` |
| `zen-symbol-git-branch-symbolic` | `git-branch` |
| `zen-symbol-git-pull-request-symbolic` | `git-pull-request` |
| `zen-symbol-hammer-symbolic` | `hammer` |
| `zen-symbol-key-round-symbolic` | `key-round` |
| `zen-symbol-lock-symbolic` | `lock` |
| `zen-symbol-logs-symbolic` | `logs` |
| `zen-symbol-mail-symbolic` | `mail` |
| `zen-symbol-memory-stick-symbolic` | `memory-stick` |
| `zen-symbol-messages-square-symbolic` | `messages-square` |
| `zen-symbol-notebook-text-symbolic` | `notebook-text` |
| `zen-symbol-notepad-text-symbolic` | `notepad-text` |
| `zen-symbol-package-symbolic` | `package` |
| `zen-symbol-puzzle-symbolic` | `puzzle` |
| `zen-symbol-radio-tower-symbolic` | `radio-tower` |
| `zen-symbol-scroll-text-symbolic` | `scroll-text` |
| `zen-symbol-send-symbolic` | `send` |
| `zen-symbol-shield-symbolic` | `shield` |
| `zen-symbol-sliders-horizontal-symbolic` | `sliders-horizontal` |
| `zen-symbol-sparkles-symbolic` | `sparkles` |
| `zen-symbol-square-play-symbolic` | `square-play` |
| `zen-symbol-table-symbolic` | `table` |
| `zen-symbol-timer-symbolic` | `timer` |
| `zen-symbol-toggle-right-symbolic` | `toggle-right` |
| `zen-symbol-workflow-symbolic` | `workflow` |
| `zen-symbol-wrench-symbolic` | `wrench` |
| `zen-symbol-zap-symbolic` | `zap` |
| `zen-tab-symbolic` | `app-window` |
| `zen-terminal-symbolic` | `terminal` |

`x`, `command`, `minus`, `plus`, `search`, `sidebar`, `columns`, `terminal`, `chevron-up`, `corner-down-left`, `arrow-up`, `arrow-down`, `arrow-left`, `arrow-right`, `arrow-up-left`, `arrow-down-right`, `chevrons-up`, `chevrons-down`, `monitor` and `server` are in the Feather-derived list below, so the MIT terms apply to them as well. Only the ISC terms apply to the rest.

The `zen-symbol-<glyph>-symbolic` icons are the glyphs a tool float's `icon:` names by SF Symbol, generated from Lucide 1.8.0 at the same stroke width 1.75. Of these, `code`, `database` and `lock` are Feather-derived.

The process chips draw the Lucide glyphs in `core/assets/icons` at their own stroke width 2, outlined the same way, as `zen-chip-<glyph>-symbolic`: `app-window`, `bot`, `columns-2`, `database`, `file-text`, `flask-conical`, `folder`, `gauge`, `hammer`, `hourglass`, `key-round`, `package`, `panel-top`, `scroll-text`, `search`, `send`, `server`, `settings`, `terminal` and `text-cursor-input`. Of these, `database`, `search`, `server` and `terminal` are Feather-derived.


```text
ISC License

Copyright (c) 2026 Lucide Icons and Contributors

Permission to use, copy, modify, and/or distribute this software for any
purpose with or without fee is hereby granted, provided that the above
copyright notice and this permission notice appear in all copies.

THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES
WITH REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF
MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR
ANY SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES
WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN
ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF
OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.

---

The following Lucide icons are derived from the Feather project:

airplay, alert-circle, alert-octagon, alert-triangle, aperture, arrow-down-circle, arrow-down-left, arrow-down-right, arrow-down, arrow-left-circle, arrow-left, arrow-right-circle, arrow-right, arrow-up-circle, arrow-up-left, arrow-up-right, arrow-up, at-sign, calendar, cast, check, chevron-down, chevron-left, chevron-right, chevron-up, chevrons-down, chevrons-left, chevrons-right, chevrons-up, circle, clipboard, clock, code, columns, command, compass, corner-down-left, corner-down-right, corner-left-down, corner-left-up, corner-right-down, corner-right-up, corner-up-left, corner-up-right, crosshair, database, divide-circle, divide-square, dollar-sign, download, external-link, feather, frown, hash, headphones, help-circle, info, italic, key, layout, life-buoy, link-2, link, loader, lock, log-in, log-out, maximize, meh, minimize, minimize-2, minus-circle, minus-square, minus, monitor, moon, more-horizontal, more-vertical, move, music, navigation-2, navigation, octagon, pause-circle, percent, plus-circle, plus-square, plus, power, radio, rss, search, server, share, shopping-bag, sidebar, smartphone, smile, square, table-2, tablet, target, terminal, trash-2, trash, triangle, tv, type, upload, x-circle, x-octagon, x-square, x, zoom-in, zoom-out

The MIT License (MIT) (for the icons listed above)

Copyright (c) 2013-present Cole Bemis

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```
