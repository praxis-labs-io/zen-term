# The rest of the core move

Both apps use one copy of each shared rule, in `zenterm-core`. 25 of 50 rules have moved. This is the order for the rest.

**On hold** through step 7 of the [house move](house-move.md). Work that had started may finish.

`core/ownership.json` has a row for each rule: its ticket, its module, and the Mac and Linux code it replaces.

## How a rule moves

Each ticket leaves both apps on the core.

1. The rule and its tests move from the Mac's Swift. They are never ported from Linux's copy.
2. The Mac switches in the same ticket, and its Swift copy is deleted.
3. Linux switches, and its copy is deleted. Where the two differ, Linux follows the Mac. Each app keeps its own default shortcuts, key names and font size.
4. The ticket sets its row to `moved`.

## The order

1. **Agents:** ZEN-1623, ZEN-1605, ZEN-1616, ZEN-1617, ZEN-1615, ZEN-1624, ZEN-1607, ZEN-1625. Linux detects no agents of its own.
2. **Workspaces, machines and the sidebar:** ZEN-1604, ZEN-1606, ZEN-1629, ZEN-1648.
3. **Palette and pickers:** ZEN-1631, ZEN-1632.
4. **`zen` commands:** ZEN-1609, ZEN-1620, ZEN-1619, ZEN-1627.
5. **Tool floats:** ZEN-1647.
6. **Layout:** ZEN-1608, ZEN-1610, ZEN-1628, ZEN-1622, ZEN-1621. It goes last, because a mistake there can lose tabs and panes.

Pages run beside these, because they wait for no other rule. ZEN-1633 moves the page menu, link and download rules. Then ZEN-1656 adds the menu, downloads and find on Linux, and ZEN-1657 opens pages from other machines.

## Open

- **There are two server clients,** `ServerKit` in Swift and `zenterm-server-client` in Rust, for one protocol. No ticket covers it. Decide after the order above, because every terminal depends on it. The choice is a module in `zenterm-core` or a crate of its own. The house move suggests its own crate, since the core runs nothing.
- **`zen` in Rust comes last, and may not happen.** The Mac app uses the same Swift libraries, so porting `zen` first would add a second copy of each. It would end the need for the static Linux Swift SDK.
