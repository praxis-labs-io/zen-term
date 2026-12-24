# Why I use ZenTerm

I want my agents to work in my environment. I don't want to move into theirs.

I'm building a game for my son. When I'm choosing a voice for a character, I want to hear
that character say a line. I want to see the artwork, read the scene and play the line
again. There's a limit to how much help I can get from a terminal full of filenames.

So I have a page open beside Pi. It has the script, the art, the voice clips and a view
of what's in flight. I can listen to the takes while the agent works on something else.
When I want to change something, the conversation is right there beside the thing we're
changing.

**ZenTerm doesn't know a thing about making games.** Pi built that interface for me.
It's a web page served from a little dev server. I spend a good part of my day in a
terminal, and some of the most useful time I spend there has nothing to do with typing
commands.

## Why I kept coming back

I built ZenTerm for myself. I had a heavily scripted Kitty setup, then a brief stint in
Ghostty. I liked what I could make my shell do. I was tired of the work it took to hold
my workflow together.

I've spent weeks working in Herdr and Rex. I love things about both. Each gave me a
reason to wonder if I should stop building ZenTerm. I kept coming back to the fiddly bits.
Which agent needs me? Where's the build it started? Can I get to it, see what went wrong
and get back to what I was doing? Most of the time I *could*. Sometimes I had to go
looking. Sometimes I had to write another script.

Those are small costs until they're the things you do all day. By the time I've found the
right terminal, I've lost the question I came to answer.

For me, clarity is being able to leave work in someone else's hands without losing my
place in it.

## The shell is common ground

I like having a conversation, a preview and the work an agent is doing in one window.
That's the appeal of an agent desktop. I want that experience with Claude Code in one
pane, Pi in another and the option to pull up Lazygit and check the diff myself.

The piece that changed how I work is `zen`, the command-line interface to ZenTerm.
The same workspace I move through with the keyboard is one Claude Code or Pi can
operate from the shell. And I don't have to be the messenger between agents.

Say a test fails on my Mac. I ask Pi, “Does it fail on Linux too?” Pi can start a helper
on the Linux machine I've connected to ZenTerm. If the helper says yes, Pi can ask it to
try the same test on `main`. I haven't had to copy a line from one pane to the other.

Whether the helper is on my Mac or the Linux machine, Pi uses the same `zen` commands
to send a message, wait for a reply or read the helper's pane. And the pane opens in my
tab either way. I can read the test output without asking for a progress report.

That distinction matters to me. When I hand off a task, I haven't handed over the only
way to see it or act on it. I can watch, step in, take over or leave it alone. I can
change which agent I use without changing where I work.

## An interface for one afternoon

Pages in ZenTerm 2.1 gave that arrangement another dimension. The shell gives an agent
a place to do the work. A page gives it a way to put the work in front of me in a form
that fits the decision.

I started planning a change to how panes and tabs move in ZenTerm with a description in
Linear and no tickets. Claude sent helpers to investigate. I wanted to see where they
disagreed, which decisions were mine and what could start without waiting on me.

I could have read through each conversation. Instead, Claude made a tracker in a scratch
folder and opened it beside our conversation. I could look at the proposed behavior,
choose between alternatives and see the build order. Linear was a good place to keep
the tickets. That page was a good place to *think through them*.

There's some irony in leaving a scripted terminal and being this excited about a script.
The difference is who has to anticipate the need and how long I have to live with the
result. I didn't have to design a planning tool before I could start planning. The page
was worth making even if I never used it again.

Sometimes the whole handoff is a sign-in. A program on my Linux machine needs me to
follow a link. I can open it on my Mac in ZenTerm, even when the address points to that
machine's `localhost`. An agent can put a sign-in in a float and wait for the callback.
While it's open, `zen` refuses to read, script or capture that page. The password is my
part of the job.

That's what makes this my terminal. I can give an agent room to work, get to anything
it starts and bring my own judgment to the parts that need it. Sometimes I want a shell.
Sometimes I want to hear a line from a game I'm making for my kid. I want both within
reach of the conversation.

[Watch the workflows in *Everyone Is Going Back to the Terminal*](https://youtu.be/3y0Xzn5BWT4) ·
[Where ZenTerm goes next](where-next.md) · [How to describe ZenTerm](positioning.md)
