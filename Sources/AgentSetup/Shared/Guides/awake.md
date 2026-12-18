## Keep the Mac awake

```sh
zen awake on --for 2h    # hold the Mac your pane runs on awake, never the display
zen awake off            # end it as soon as the work is done
zen awake status         # what holds that Mac awake, as JSON
```

- Hold it before long work that runs while the user is away: a build, a test suite,
  a migration, or helpers you wait on. Skip it for work that ends in a few minutes.
- Pass `--for` with a generous estimate, so a hold you forget still ends. Without it
  the hold lasts until `off` or your pane exits.
- The hold is on the machine your pane runs on, and lasts with no ZenTerm window
  open. Only a Mac takes one: on Linux or Windows `on` refuses.
- Run `zen awake off` when the work ends, before you report. Your pane closing ends
  the hold too, and the user turning Keep Awake off on that Mac ends its holds. A
  `--keep` pane stays open after its program exits, so it holds until `off`.
- `on` refuses below the battery stop the user set. Don't retry it; carry on.
