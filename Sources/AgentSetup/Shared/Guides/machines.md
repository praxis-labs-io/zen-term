## Other machines

```sh
zen machine ls                                        # the machines this machine's server has added
zen pane run --machine air --name tests --wait --pretty --timeout 600 -- swift test   # runs on air, as your helper
zen pane read air/t7 --lines 40                       # a pane on air, by its address
```

- `--machine` takes a name from `zen machine ls`, and only a connected machine
  takes a run. Add Machine in ZenTerm adds and removes machines.
- A helper on another machine opens as a float in your tab, as one here does.
  With `--tab` or `--outlive-parent` it opens in a new tab of that machine's
  workspace holding its folder, else in a new workspace at that folder.
  `--split` and `--pane` don't combine with `--machine`.
- `zen pane split` beside a pane on another machine, and `zen tab new` in its
  workspace, start on that machine too: a split in that pane's folder there, a
  tab in `--cwd` or that machine's home.
- `--cwd` names a folder on that machine and starts with `/` or `~/`. Without
  it, the run starts in your folder when a workspace there holds it, else in
  that machine's home.
- A helper on another machine is still yours: `zen wait`, `zen pane read`,
  `zen pane send` and its notes work as for a helper here. It reports to you
  by your address as its machine reaches you, which its `zen context` names.
- In a pane a Mac's app started on another machine, `zen pane open` opens
  the page in that Mac's app, even when that machine runs an app of its own, beside your pane or in a
  tab behind it, and `localhost` is your machine's, through a forward. A
  file is your machine's too: its server serves the folder.
  `navigate`, `read`, `eval`, `console`, `snapshot` and `close` reach the
  pages your pane opened, and a snapshot lands in your machine's temporary
  folder unless `--out` names a file.
