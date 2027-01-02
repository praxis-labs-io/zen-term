# iPhone app

SwiftUI. It shows the agents a Mac runs and sends answers to them. It talks only to the [bridge](../../bridge/README.md), a Node program on that Mac.

[The README](README.md) says how to run it in the simulator, test it and put it on a phone. `node made-up-bridge.mjs` gives it made-up agents, so you need no real ones.

## What goes where

- **The bridge decides and words everything. The app only draws.** The list's order, a row's words, what it takes and the theme's colors all come from there. A rule goes in the bridge, so the next phone app has it too.
- **The bridge copies some rules from the Mac app,** such as which program is an agent. They belong in `zenterm-core`. Change both until they move. `core/ownership.json` lists each copy, and `bin/check-rule-ownership` refuses to let a file that holds one grow.
- **An app file that draws nothing needs an entry in `core/ownership.json`,** with its reason. The same check refuses one without.

## Traps

- **The app never sends the token.** `BridgeLine.swift` is its only way to the network. It sends a pass that is good for one run of the bridge, and believes no answer without the bridge's proof. A test fails when another file reaches the network, or when a route has no test.
- **Update the bridge before the app.** An older bridge can't show what it is, so the app doesn't connect to it. An older app works with a newer bridge.
- **There is no live terminal.** The Ghostty that ZenTerm pins builds no iOS library, so the app shows the screen as text, or as a grid for a full-screen program.
- **A spoken message never leaves the phone as sound.** The phone writes it down itself. One that can't shows no microphone.
- **CI builds the app and doesn't run its tests.** Run them yourself.
- **Port 4180 is the bridge a person's phone uses.** Give yours another port and another `--state` folder.
- **The bridge has more of its own,** under [What to know before you change it](../../bridge/README.md#what-to-know-before-you-change-it).

## The files

`AppModel.swift` holds what the app knows. `Bridge.swift` asks the bridge over `BridgeLine.swift`, and `KeptBridge.swift` keeps the code in the keychain. `ListScreen.swift` and `AgentScreen.swift` draw. `OpenTerminal.swift` holds one terminal and runs one action on it at a time. `GridView.swift` draws a full-screen program, and `ZoomView.swift` zooms it.
