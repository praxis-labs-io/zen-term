# Page templates

Pages an agent fills in and shows the user in a ZenTerm web pane. They work from any repo.

| Template | Use it for |
| --- | --- |
| `tracker` | the live state of an epic or a batch of tickets, with its spec and designs |
| `spec` | reading a spec on its own, with diagrams, callouts and ticket states |
| `designs` | presenting finished designs, with the decisions behind each one |
| `zen-design` | designing a React component or a page prototype with the user |

## Use one

```sh
~/Dev/zen-term/page-templates/new <template> <folder>
```

1. Copy it into a folder git ignores, such as `.build/<name>`, or a temporary folder for short work. The command refuses a
   folder that exists.
2. Read `RECIPE.md` in the new folder. It says what to edit and how to open the page.
3. Replace the example content before you show the page.
4. Edit the copy from then on. The page reloads when you save. Keep one page per piece of work.

Change a template only when the user asks for the change in every later page. Never put a project's own content in one.
