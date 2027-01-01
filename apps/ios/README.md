# ZenTerm for iPhone

A SwiftUI app for people who use ZenTerm on a Mac. It lists the agents and programs ZenTerm runs, alerts you when an agent
needs you, and lets you answer. It talks to the [bridge](../../bridge/README.md), which runs on the Mac.

It is ZenTerm on the Home Screen, and Companion in the code. It is not in the App Store.

## Run it in the simulator

It needs Xcode 27, and Node.js 22 or newer.

```sh
cd apps/ios
node make-assets.mjs            # copies the app icon and the program icons into the app. Run it again when they change
node made-up-bridge.mjs         # in another pane. Made-up agents that react to an answer. Add `4184 light` for a light theme
xcrun simctl boot "iPhone 17"   # add `open -a Simulator` to see it
xcodebuild build -scheme Companion -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath .build
xcrun simctl install booted .build/Build/Products/Debug-iphonesimulator/Companion.app
xcrun simctl launch booted com.drucial.ZenTerm.companion
```

Paste this code into the app. It keeps it for the next launch:

```json
{"address":"http://localhost:4184","token":"x"}
```

To see a change, build, install and launch again. `xcrun simctl io booted screenshot <file>` takes a picture.

## Test it

The tests in `CompanionUITests` drive the app against the made-up bridge. An answer changes a made-up agent, so start that
bridge again before each run.

```sh
TEST_RUNNER_COMPANION_CODE='{"address":"http://localhost:4184","token":"x"}' \
  xcodebuild test -scheme Companion -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath .build \
  -skip-testing:CompanionUITests/AlertTests
```

iOS asks about alerts once for each install. Run `AlertTests` by itself, with one simulator booted, after
`xcrun simctl uninstall booted com.drucial.ZenTerm.companion`.

CI builds the app and its tests without signing. It does not run the tests.

## Put it on a phone

The phone needs iOS 26 or later.

1. Write `DEVELOPMENT_TEAM = <your team's ID>` to `Config/Local.xcconfig`. Git ignores it.
2. Choose the phone in Xcode and run.
3. Start the bridge for a phone, as [its README](../../bridge/README.md#on-your-phone) says, and scan the code it shows.

The code holds the address and the token, and **gives whoever scans it your shell**. The app keeps it in the keychain, on that
phone only, readable while the phone is unlocked. It takes an `https` address alone, or `localhost` for the simulator.

## What to know before you change it

- **The bridge decides and words everything, and the app only draws.** The list's order, a row's words, what it takes and the
  theme's colors all come from there. A rule goes in the bridge, so the next phone app has it too.
- **There is no live terminal.** The Ghostty that ZenTerm pins builds no iOS library, so the app shows the screen as text, or as
  a grid for a full-screen program.
- **A message can be spoken.** The phone writes it down itself, and no sound leaves it. A phone without that recognition shows no
  microphone.

`Companion.swift` holds what the app knows, `Bridge.swift` talks to the bridge, and `KeptBridge.swift` keeps the code in the
keychain. `ListScreen.swift` and `AgentScreen.swift` draw. `OpenTerminal.swift` holds one terminal and runs one action on it at
a time. `GridView.swift` draws a full-screen program, and `ZoomView.swift` zooms it.
