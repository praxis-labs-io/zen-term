# Pi native evaluation fixtures

`bin/pi-native-eval` checks Pi's current startup, a thin-skill stand-in, and the
native injected adapter without reading user configuration or contacting a paid
model.

The runner creates a fresh temporary agent directory, session directory,
workspace, model endpoint, and `PATH` for every case. `fake-zen` accepts only
the fixture commands and records every argv. `scripted-wiring-fixture` is one
loopback script for checking Pi and extension wiring. It does not simulate a
real model, model quality, provider caching, or provider latency.

`current-extension.js` and `current-skill.md` pin the baseline that existed when
ZEN-1402 was implemented. Baseline results do not change when the source copies
change later.

Check the pinned current and thin startup paths:

```sh
bin/pi-native-eval
```

Check the real Pi runtime with the shipped extension and shared policy:

```sh
bin/pi-native-eval --adapter cli/Sources/AgentSetup/Pi/zenterm.js
```

Compare all three startup paths for every recorded scenario only when a full
comparison is needed:

```sh
bin/pi-native-eval \
  --adapter cli/Sources/AgentSetup/Pi/zenterm.js \
  --variant current \
  --variant thin \
  --variant injected \
  --scenario all
```

Each run writes a Markdown report, machine-readable results, recorded model
requests, and Pi's JSON events under a fresh
`.build/pi-native-eval/<timestamp>/` directory. The report records the request
payload size and time from Pi launch until the fixture emits the first task action.
Cache reads are not reported because the fixture has no provider cache.
