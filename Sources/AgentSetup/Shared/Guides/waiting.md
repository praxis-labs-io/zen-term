## Waiting

- Run every `zen wait` and `zen pane run --wait` the way `zen context` says your
  shell tool should, with `--timeout 600`, so it answers with its result
  instead of every 90 seconds.
- Where a wait holds your turn, do your other work first and say what you are
  waiting for. Wait this way for helpers, commands and a sign-in's `--url`.
- Never sleep or poll. Use `zen wait <pane>`, `zen wait <pane> --output "<text>"`
  or `zen wait --children any|all`, with `--output` only for text you have seen
  the command print.
- Hold one wait per pane: `zen pane run --wait` and `zen pane send --wait`
  already are one. Run one wait per command: a message that arrives during the
  first of two chained waits doesn't end the second.
- `--pretty` on any wait prints a short answer. The default is JSON.
- `zen wait` answers within 90 seconds by default, and 600 at most. A longer
  `--timeout` waits 600, and the answer carries `timeoutCapped`. `timeout` is
  a check-in, not a failure, though it exits 5: wait again,
  and don't report it to the user.
- A wait exits 0 when the program exited 0, the text appeared or the agent
  stopped. It exits 4 when the program exited with another code or none, 5 on
  `timeout`, and 6 when the pane you wait on sent you something, or with
  `--children`, when any pane did. It prints its answer either way, so read the
  answer, not only the exit code.
- `--children all` exits 4 only for a helper whose program failed or that the
  user closed, not for one an agent closed. `--children any` still answers when
  another agent closes a helper, and exits 4.
- `zen wait` on a `--keep` pane whose command has ended exits 1 within
  seconds and says so, since its shell would hold the wait. Read the pane
  instead. A shell nobody started with `--keep` is waited on until it exits.
- A message from a pane you don't wait on reaches you as input. From Pi it also
  ends the wait, unless you pass `--target-only`.
- Read a pane's state from `zen pane get` or `zen list` (`busy`, and `agent`
  with `state` and `status`), never from its screen.
