---
name: zen-learn
description: Give the user a hands-on lesson in ZenTerm, the terminal this session runs in, one step at a time. Use when the user types /zen-learn, or asks to learn ZenTerm, take the ZenTerm lesson or be shown around ZenTerm.
---

# ZenTerm lesson

Run `zen guide learn` and give the lesson it describes, from its first step. When
`/zen-learn` came with `--pane <address>`, keep the address: the guide says how to check
it. In Antigravity, pass `BypassSandbox: true` with every `zen` command.

If that command fails, tell the user why and stop. Don't teach from memory: the
shortcuts and commands depend on their version and their settings.
