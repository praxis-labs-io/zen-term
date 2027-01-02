# ZenTerm for iPhone

A SwiftUI app for people who use ZenTerm on a Mac. It lists the agents and programs ZenTerm runs, alerts you when an agent
needs you, and lets you answer. It talks to the [bridge](../../bridge/README.md), which runs on the Mac.

It is not in the App Store.

## Run it in the simulator

It needs Xcode 27, and Node.js 22 or newer.

```sh
cd apps/ios
node make-assets.mjs            # copies the app icon and the program icons into the app. Run it again when they change
node made-up-bridge.mjs         # in another pane. Made-up agents that react to an answer. Add `4184 light` for a light theme
xcrun simctl boot "iPhone 17"   # add `open -a Simulator` to see it
xcodebuild build -scheme ZenTerm -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath .build
xcrun simctl install booted .build/Build/Products/Debug-iphonesimulator/ZenTerm.app
xcrun simctl launch booted com.drucial.ZenTerm.ios
```

Paste this code into the app. It keeps it for the next launch:

```json
{"address":"http://localhost:4184","token":"x"}
```

To see a change, build, install and launch again. `xcrun simctl io booted screenshot <file>` takes a picture.

## Test it

`ZenTermTests` tests the app's own rules against a stand-in for the bridge, and for another program on its port.
`ZenTermUITests` drives the app against the made-up bridge. An answer changes a made-up agent, so start that bridge again
before each run. It also runs another program on the next port, and on its own port while it is away. `ConnectionTests`
starts without a code. The code outlives the app, so reset the simulator's keychain first.

```sh
xcrun simctl keychain booted reset
TEST_RUNNER_ZENTERM_CODE='{"address":"http://localhost:4184","token":"x"}' \
  xcodebuild test -scheme ZenTerm -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath .build \
  -skip-testing:ZenTermUITests/AlertTests -skip-testing:ZenTermUITests/HiddenAlertTests
```

iOS asks about alerts once for each install. Run `AlertTests` and `HiddenAlertTests` each by itself after
`xcrun simctl uninstall booted com.drucial.ZenTerm.ios`. With more than one simulator booted, give its ID in place of
`booted`, and to the made-up bridge as `SIMULATOR=<id>`.

CI builds the app and its tests without signing. It does not run the tests.

## Put it on a phone

The phone needs iOS 26 or later.

1. Write `DEVELOPMENT_TEAM = <your team's ID>` to `Config/Local.xcconfig`. Git ignores it.
2. Choose the phone in Xcode and run.
3. Start the bridge for a phone, as [its README](../../bridge/README.md#on-your-phone) says, and scan the code it shows.

The code holds the address and the token, and **gives whoever scans it your shell**. The app keeps it in the keychain, on that
phone only, readable while the phone is unlocked. It takes an `https` address alone, or `localhost` for the simulator.

**Update the bridge before the app.** The app does not connect to a bridge that cannot show what it is, and an older one
cannot. It says that the bridge needs an update, keeps its code, and connects once the new bridge runs. An older app works
with a newer bridge.

[What to know before you change it](AGENTS.md).
