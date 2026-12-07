<p align="center"><img src="docs/icon.png" width="128" alt="FocusBlock icon"></p>

# FocusBlock

A tiny macOS menu-bar app that blocks distracting apps and websites during your work blocks, inspired by [Opal](https://www.opal.so). It works with any Chromium browser (Chrome, Helium, Brave, Edge, Arc, Vivaldi…).

One Swift file, no dependencies, about 550 KB.

## Features

- **Work blocks:** pick the days and a start and end time. Add as many blocks as you like.
- **Blocked apps:** pick apps from /Applications. They're hidden as soon as they come to the front, never quit, so you can't lose unsaved work.
- **Blocked sites:** the browser tab is replaced with a "Focus time" page. Subdomains are covered too, so `youtube.com` also blocks `www.youtube.com`.
- **15-minute breaks:** start one from the menu bar and end it early if you want.

| Settings | Menu bar | Block page |
| --- | --- | --- |
| <img src="docs/settings.png" width="320" alt="Settings window with work blocks, blocked apps and blocked sites"> | <img src="docs/menu.png" width="200" alt="Menu-bar popover with status and break button"> | <img src="docs/block-page.png" width="320" alt="Block page showing Focus time and the blocked site"> |

## Install

Download `FocusBlock.dmg` and drag the app to Applications. Or build it yourself (needs the Xcode command-line tools and macOS 14 or later):

```sh
./build.sh            # build/FocusBlock.app, then runs the self-test
./build.sh --install  # also copies it to /Applications and opens it
./build.sh --dmg      # also creates build/FocusBlock.dmg
```

The first time FocusBlock checks a browser, macOS asks you to let it control that browser. Click **Allow**.

## How it works

- **Apps:** FocusBlock watches which app is in front. If that app is on your list during a work block, it gets hidden.
- **Sites:** every 2 seconds, FocusBlock uses AppleScript to read the address of the front browser tab. If the site is blocked, it swaps the address for the block page. A browser counts as Chromium if it has an AppleScript dictionary and a `<Name> Framework.framework`, so new Chromium browsers work without code changes.

## Limitations

- Only the active tab of the front browser window is checked.
- Safari and Firefox aren't supported.
- Work blocks can't cross midnight. Split an overnight block into two.
- The app is only signed for the Mac that built it and isn't notarized. On another Mac, right-click it and choose **Open** the first time.

## Development

- `swift tools/make-icon.swift` regenerates `Resources/AppIcon.icns` and `docs/icon.png`.
- `build/FocusBlock.app/Contents/MacOS/FocusBlock --render-screenshots docs` re-renders the settings and menu screenshots using demo data.
