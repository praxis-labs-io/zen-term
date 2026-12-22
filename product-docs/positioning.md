# How to describe ZenTerm

[Why I use ZenTerm](why-zenterm.md) is the founder's account. [Where ZenTerm goes next](where-next.md)
is the product direction. This is copy for the product people can download today, followed by the
language from the conversation that informed it.

## Positioning for 2.1

**Who it's for:** Developers who work in a shell, use coding agents and want to see and take part
in the work they delegate. They might use Claude Code for one task and Pi for the next. They have
editors, scripts and command-line tools they intend to keep.

**What sets it apart:** Start with the appeal of an agent desktop: the conversation, the work and
the controls to step in, together. Show what changes when the shell is the starting point. With
`zen`, an agent can start a helper on a connected machine, trade messages with it and read its
pane the same way it would on your Mac. You can step into that pane with your own tools. That's a
stronger demonstration than a list of supported agents or a claim that no other terminal can do it.

## Homepage copy

### Preferred headline

The workspace belongs to you, not the model provider.

### Subhead

ZenTerm is a native Mac terminal where you and your coding agents share a workspace. With the `zen`
CLI, Claude Code and Pi can hand work to helpers and talk to them on your Mac or a machine you've
connected to ZenTerm. Inspect the build with your own tools or try the result in a web page beside
the conversation.

### Keep Your Hands on the Tools

Ask Claude Code to find out why a build fails on Linux. Claude can start a helper there, wait for
it to send back the first error and ask it to try a fix. They trade messages with the same `zen`
commands they'd use on your Mac.

The helper's pane opens in your tab. Read the build output, check the diff in Lazygit or take over
at the keyboard. No progress report required.

### Let the Agent Show You What It Made

A running app tells you more than a description of one. An agent can open the app in a page beside
your terminal, inspect it and take a snapshot. You can use the page yourself and talk through a
change with the result in view.

Sometimes the page *is* the tool. Ask Pi to build a page to compare character art and play voice
takes, or ask Claude Code for a map of which tickets can start and which ones need a decision.
It's HTML the agent writes for your task. You don't have to install a plugin for either one.

### Run It on Linux. Open It on Your Mac.

Start a dev server on a Linux machine over SSH. Open its `localhost` link on your Mac. When an agent
needs you to sign in, it can put the page in a float and wait. While the float is open, `zen` can't
read the page, run scripts in it or take a snapshot.

### Short description

ZenTerm is a native macOS terminal for working with coding agents. Run agents and shell tools on
Macs and Linux machines, see who needs you and open the results beside your conversation.

## Source copy bank: editorial archive, not homepage copy

These are excerpts from the product conversation following [the ZenTerm 2.1 video](https://youtu.be/3y0Xzn5BWT4).
The first group is Drew's wording, including the original spelling. The rest is language proposed in
the discussion, **not** customer quotes or statements attributed to Drew. Preserve the distinction
between a product thesis and a feature guarantee.

### Drew: why the desktop and the shell both matter

> for me the biggest game changers have been the zen cli and associated tighter integration with claude and pi specifically and now webpanes have changed the way I work daily.

> The way I see it is sort of like c;laude and codex desktop apps with docks and agent split viewes but actual terminal access, other cli tools available and multi agnet workflows in a single tool. so claude code meets claude design, meets codex and work on some level, but all orchestrated from a shell.

> there are all of these fidly bits in both that slowed me down, obscured what I needed to see or made accessing what I needed when I needed it a chore or something I had to script together.

### The shared working environment

> The shell is the common ground. `zen` is the common language.

> ZenTerm is a shared working environment for humans and coding agents, built around the shell. It gives agents the ability to organize, execute and present their work using the same tools and surfaces available to the developer, without restricting either to a particular agent ecosystem.

> You start with a real computing environment and give agents the ability to inhabit and operate it alongside you.

> The workspace belongs to you, not the model provider.

### Seeing the work

> The agent doesn't have to describe everything it has done for you to understand it. It can put the work in front of you.

> You don't have to ask the agent to retrieve everything for you. You can go to it yourself.

> And critically, neither of you needs to own the entire interaction.

### The life of an interface

> You're generating user interfaces for the duration of a task.

> It can be worthwhile to create a bespoke interface even if you will only use it for twenty minutes.

> The shell provides the agent with a general-purpose execution environment.
>
> The web provides the agent with a general-purpose presentation environment.
>
> ZenTerm supplies the relationship between them.

### The question to keep

> What capabilities would make it easier for an agent to construct exactly the pane you need, without us having to anticipate what that pane is?
