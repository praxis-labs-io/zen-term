#!/usr/bin/env node
// Makes the app's asset catalog: ZenTerm's own icon, and the program icons the bridge can name.
import { copyFileSync, mkdirSync, rmSync, writeFileSync } from "node:fs";
import { ICON_MARKS } from "../../bridge/program-icons.mjs";

const catalog = new URL("Companion/Assets.xcassets/", import.meta.url);
const appIcon = new URL("../macos/icon/zen-term-avatar-1024.png", import.meta.url);
const resources = new URL("../macos/Sources/ZenTerm/Resources/", import.meta.url);
const info = { author: "xcode", version: 1 };
const write = (path, contents) => writeFileSync(new URL(path, catalog), JSON.stringify(contents));

rmSync(catalog, { recursive: true, force: true });
mkdirSync(catalog, { recursive: true });
write("Contents.json", { info });
mkdirSync(new URL("AppIcon.appiconset/", catalog));
copyFileSync(appIcon, new URL("AppIcon.appiconset/icon.png", catalog));
write("AppIcon.appiconset/Contents.json", { images: [{ filename: "icon.png", idiom: "universal", platform: "ios", size: "1024x1024" }], info });
for (const mark of ICON_MARKS) {
  mkdirSync(new URL(`${mark}.imageset/`, catalog));
  copyFileSync(new URL(`${mark}.svg`, resources), new URL(`${mark}.imageset/${mark}.svg`, catalog));
  write(`${mark}.imageset/Contents.json`, {
    images: [{ filename: `${mark}.svg`, idiom: "universal" }],
    info,
    properties: { "preserves-vector-representation": true },
  });
}
