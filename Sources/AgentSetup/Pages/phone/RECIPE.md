# Phone

One screen or site in Safari on an iPhone: the frame, the status bar and the floating address bar. The page scrolls
under the bar, which shrinks on the way down and opens on the way up.

This is a starting point, not a required format. What the user describes wins. See "Change the page" below.

```sh
zen pane open <folder>/index.html --split right --width 440pt --name <name>-phone
```

## What to edit

- `data.json` holds `title`, `address`, `src` and `background?`. Replace all of the example.
- `screen.html` is an example. Replace it with the screen you are designing, or delete it when `src` is a site.

| Field | Holds |
| --- | --- |
| `title` | the page's title |
| `address` | the domain the bar shows, such as `example.com` |
| `src` | the page on the phone: a file in this folder, a path or a full URL |
| `background` | the page's color, for when the phone can't read it. See "A site on a dev server" |

## A screen you are designing

Write it as `screen.html` beside this file and add `<meta name="viewport" content="width=device-width, initial-scale=1">`.
The page is 402 pixels wide. The phone reloads when you save.

## A site on a dev server

A browser lets this page look inside another only when both have the same address, host and port. The phone needs that
for Safari's heights, the bar's movement and the page's color.

- **For all of it, put this folder where the dev server serves files**, such as `public/phone`. Set `src` to a path such
  as `/`, and open `http://localhost:<port>/phone/index.html`. Keep the folder out of commits, and delete it when the
  user is done.
- **From any other folder**, set `src` to the full URL. The site shows at Safari's height with the bar open. The bar
  does not shrink, and the page does not run under it. Set `background` to the site's color. Reload opens `src` again,
  because this page can't see where a link led.
- **On another machine**, use the first way. A framed `localhost` address on another port loads from the user's own Mac.
- A site that refuses to be framed shows nothing. Most sites on the web do. Use the first way for one you are building.

## What it gives a page

| | Bar open | Bar shrunk |
| --- | --- | --- |
| `innerHeight` and `dvh` | 714 | 754 |
| `svh` | 714 | 714 |
| `vh` and `lvh` | 754 | 754 |

- An element fixed or stuck to the bottom stays above the bar, and a full-width fixed one runs its color down behind it.
- The page's end scrolls clear of the bar.
- These still see 812: media queries on height, `vh` in a `style` attribute, and a stylesheet from another address. Put
  a screen's own heights in a stylesheet.

## Check the page inside

```sh
zen pane eval <name>-phone "const page = document.querySelector('iframe').contentWindow; return page.innerHeight"
zen pane eval <name>-phone "document.querySelector('iframe').contentWindow.scrollTo(0, 600)"
zen pane snapshot <name>-phone --out phone.png
```

The first two need the same address. A snapshot leaves out the blur behind the bar.

## Change the page

| To change | Edit |
| --- | --- |
| the phone's size, frame and colors, or the bar | `phone.css` |
| the heights, when the bar moves, what its buttons do | `phone.js` |
| the time, the icons, anything beside the phone | `index.html` |

## Rules

- It is a picture of a phone, not a phone. The Mac's browser draws the page, with a pointer that hovers. Say so when the
  user is checking touch, speed or a Safari bug, and suggest a real iPhone or the iOS Simulator.
- For two or more screens side by side, start from `zen page new designs`.
