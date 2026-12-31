# Page templates

This folder holds `zen-design`: a canvas for designing a React component or a page prototype with the user. It does
not ship with the app.

A tracker, a spec page, a designs page, a phone and a blank themed page ship with ZenTerm, in
`Sources/AgentSetup/Pages`. Start one with `zen page new <template> <folder>`. `zen guide show` says which to pick.

## Use zen-design

```sh
cp -R ~/Dev/zen-term/page-templates/zen-design <folder>
```

1. Copy it into a folder that does not exist yet and that git ignores, such as `.build/<name>`, or a temporary folder
   for short work.
2. Read `RECIPE.md` in the new folder. It says what to edit and how to open the page.
3. Replace the example content before you show the page.
4. Edit the copy from then on. The page reloads when you save. Keep one page per piece of work.

Change the template only when the user asks for the change in every later page. Never put a project's own content in
it.
