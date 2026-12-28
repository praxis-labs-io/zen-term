# Linux client

Consolidated research, spikes, and implementation plan for native Linux support. Phase 0 technical gates passed on 28 December 2026 across AMD Radeon Vega, Intel Arc B390, and macOS `arm64`, and Phase 1 (`zenterm-core`) is approved to start. Nothing in this folder describes a shipped Linux desktop app.

| File | Holds |
| --- | --- |
| [plan.md](plan.md) | Target architecture (AppKit on macOS, Rust `gtk4-rs` and `webkit6-rs` on Linux, shared Rust `zenterm-core`), phased plan, parity rules, and risks |
| [research.md](research.md) | Consolidated research from 16 December 2026 (`aa8037d8b`) and 28 December 2026 (`39a02e703`) comparing shared Swift + GTK 4, GPUI, and shared Rust + GTK 4 |
| [ghostty-spike.md](ghostty-spike.md) | Completed Linux Ghostty embedding spike (`ZEN-1422` through `ZEN-1428` on `origin`, passed with limits on 21 December 2026) and remaining follow-up checks |
| [desk-handoff.md](desk-handoff.md) | Handoff brief to start the Phase 0 Linux validation session on `omakase-desk` (AMD Radeon Vega, Omarchy) |
| [headless-machine.md](headless-machine.md) | Headless Linux server layout fixes (`ZEN-1201`, `ZEN-1302`) needed while a Linux machine runs no local app |
