# zenterm-core

The rules both desktop apps share, in Rust. A rule is an order, a name, a state or a refusal. Each app draws its own view over it. `assets/` holds the page styles, page scripts and program icons both apps draw.

## Who calls it

- **The Linux app** uses the crate directly.
- **The Mac app and `zen`** use it through Swift code that UniFFI makes, in `ZenTermCore`.
- **The bridge and the iPhone app don't use it yet.** The bridge copies a few rules.

## Change it and see it

```sh
cargo test --manifest-path core/Cargo.toml -p zenterm-core
cargo test --manifest-path core/Cargo.toml -p zenterm-core --features ffi
bin/build-zenterm-core      # then build the Mac app
```

- **Run `bin/build-zenterm-core` after every change.** The Mac app links the last build, and `bin/run` stops when it is out of date.
- **A changed name or type breaks two apps.** Change the Swift callers, `apps/linux` and the core in one pull request. The Mac can't build the Linux app, so CI checks that half.

## Rules for the code here

- **No UI library, and nothing that runs on its own.** No windows, timers or connections. It answers what it is asked.
- **Pass `Platform` in, never `cfg(target_os)`.** One test run then covers both apps. CI tests the core only on Linux, so a Mac half chosen at compile time goes untested. File access is the one exception.
- **Make each call do a whole job.** Every call from Swift copies its arguments, so don't call once per row or per frame.
- **A saved field an older app can't ignore raises the layout's schema.** An app reads the field it doesn't know as missing, and drops it when it saves.

## Moving a rule here

`ownership.json` has a row for each rule: the module it belongs in and the code it replaces. `bin/check-rule-ownership` holds the code to it, and says what is wrong. A copy in the bridge or the iPhone app has its own row, which stays `pending` after the desktop apps' rule moves.

1. Port the rule and its tests from the Mac's Swift, never from Linux's copy.
2. Switch the Mac and delete its copy. Then do the same on Linux.
3. Set the row to `moved`.

A new module needs a row too. [The order for the rest](../planning/specs/core-move.md) is a plan.

**Look here before you write a rule in an app.** If it exists, call it. If only one app needs it today, it still goes here.

## More

- [Design system](docs/design-system.md): the rules both apps draw by. `tokens.rs` has the numbers.
- [Files in `~/.zenterm`](docs/storage.md): what goes there and how to write it
- [Copy](docs/copy.md): the rules for any word a person reads
