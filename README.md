# Safari for Tinycast

Searches Safari's open tabs, iCloud tabs, bookmarks, history and Reading List.

This is a native Swift extension for [Tinycast](https://github.com/abue-ammar/tinycast), an
open source launcher for macOS. It brings over Raycast's
[Safari](https://github.com/raycast/extensions/tree/main/extensions/safari) extension and runs without
Raycast and Node.js. Nothing it reads leaves your Mac: it has no network code, and the site icons come from
Safari's own cache.

See also [Kill Process for Tinycast](https://github.com/tlhc/tinycast-kill-process).

> [!IMPORTANT]
> Release builds of Tinycast can't run native extensions yet. Until they can, this needs
> **Tinycast Dev**, a debug build that you make yourself. It has its own settings, so it can stay
> next to the normal app.

## Commands

| Command | |
| --- | --- |
| Search Tabs | The tabs on this Mac, then the iCloud tabs of your other devices. |
| Search Tabs, Bookmarks and History | A few results of each. |
| Search History | The last 100 pages that match, by day. |
| Search Bookmarks | All folders, or the one you choose. |
| Search Reading List | Unread pages first, or only those. |
| Add to Reading List | Adds the current tab. |
| Copy Address of Current Tab | |
| Copy Current Tab as Markdown Link | |
| Close Other Tabs | Keeps only the current tab of the window. |
| New Safari Window | |

A page matches when it has every word of the search, in any order and without regard to case and accents.
Chinese titles are also found by pinyin: both `biaoti` and `bt` find 标题. In the history, accents have to match and
pinyin finds nothing.

| Action | Shortcut |
| --- | --- |
| Switch to Tab, or Open in Safari | Return |
| Open in New Window | |
| Copy Address | ⌥⌘. |
| Copy Title | ⇧⌘. |
| Copy as Markdown Link | ⌃⌘. |
| Close Tab | ⌃X |
| Reload | ⌘R |

## Permissions

- **Automation**, to see the open tabs and to open or close pages. macOS asks the first time.
- **Full Disk Access**, for iCloud tabs, bookmarks, history, the Reading List and site icons. Turn it on for
  Tinycast Dev in System Settings › Privacy & Security. Open tabs work without it.

## Not included

Compared with the Raycast extension, this one can't open private windows or reopen the last session, because
Safari offers that only in its menus. Tinycast's own Search Menu Bar Items command reaches both. Safari Technology
Preview, quicklinks, tag colours and tidying up titles with AI are left out too.

## Install

You need an Apple silicon Mac with macOS 26 or later, and Xcode 27 to build Tinycast Dev.

1. Build and open Tinycast Dev. The commit is the one that this extension was tested with.

   ```sh
   git clone https://github.com/abue-ammar/tinycast.git && cd tinycast
   git checkout 84261ea0b660adc2a86dbae05b8154d365d87963
   xcodebuild -project Tinycast.xcodeproj -scheme Tinycast -configuration Debug \
     -derivedDataPath build/DerivedData CODE_SIGN_IDENTITY=- build
   open "build/DerivedData/Build/Products/Debug/Tinycast Dev.app"
   ```

   With this ad hoc signature macOS forgets the app's permissions after each build. Tinycast's
   [signing guide](https://github.com/abue-ammar/tinycast/blob/main/docs/signing.md) has a way around that.

2. In its **Settings › Manage Extensions**, turn on **Enable Extensions**. Then select **Developer Mode** in the
   sidebar and turn on **Run bundles from the developer folder**.

3. Put the extension into that folder:

   ```sh
   folder="$HOME/Library/Application Support/com.abueammar.tinycast.dev/DeveloperExtensions"
   curl -fLO https://github.com/tlhc/tinycast-safari/releases/latest/download/safari.tcext.zip
   mkdir -p "$folder" && ditto -xk safari.tcext.zip "$folder"
   ```

   The release isn't notarized. If you download it with a browser instead, macOS blocks it until you run
   `xattr -dr com.apple.quarantine "$folder/safari.tcext"`.

## Build

This takes the place of step 3:

```sh
git clone https://github.com/tlhc/tinycast-safari.git && cd tinycast-safari
swift test
./scripts/pack.sh
folder="$HOME/Library/Application Support/com.abueammar.tinycast.dev/DeveloperExtensions"
mkdir -p "$folder" && ditto -xk build/safari.tcext.zip "$folder"
```

`Sources/Safari/Protocol` holds the message types of Tinycast, because its extension SDK isn't public yet. To
update them, change `TINYCAST_COMMIT` and run `./scripts/sync-protocol.sh <Tinycast checkout>`.

## License

AGPL-3.0-or-later, the license of the files copied from Tinycast. See [NOTICE.md](NOTICE.md) for the work this
builds on. This project has no connection to Raycast, Apple or the makers of Tinycast.
