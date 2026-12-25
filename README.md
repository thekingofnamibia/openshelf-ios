# Open Shelf

Open Shelf is a free iOS app to find and read public-domain books. Search for a
title, author or keyword, download the EPUB and read it on your iPhone or iPad.
It runs on iOS 8.0 and later, including old 32-bit devices.
No account, no ads, no tracking.

## Features

- **Featured books on the home screen.** A fresh list from Project Gutenberg and
  Standard Ebooks, ready to open.
- **Search by title, author or keyword.** Results show a cover preview, the
  author and a short summary.
- **Download EPUB books.** Books are saved in the Library on your device and
  stay there until you remove them.
- **Built-in reader.**
  - Real page turning that follows your finger, with a soft snap to the next page.
  - Swipe past the first or last page to go to the chapter before or after.
  - Tap a page to hide the navigation bar and the toolbar. Tap again to show them.
  - Chapter list with the current chapter marked.
  - Your position is saved for each book.
  - Text size and page theme (Light, Sepia, Dark).
- **Settings tab.** Set the text size, choose the page theme, clear the book
  cache, add your own book sources and add plugins.
- **Your own sources.** Add any OPDS book feed by URL in Settings. Its books show
  up in search and on the home screen. If the feed supports OpenSearch, search
  works on it. You can also put `{query}` in the URL to set the search address.
- **KOReader plugins.** Add plugins made for KOReader from a GitHub link in
  Settings. A plugin can add its own menu with actions. Open Shelf has a small
  Lua engine and a part of the KOReader plugin API: menus, messages, confirm
  boxes, input boxes, button dialogs, a path chooser, HTTP downloads, JSON, URL
  parsing, hashes, screen size, file access and settings.
- **iPhone and iPad.** Full screen. Portrait on iPhone, portrait and landscape
  on iPad.
- **Works offline.** After a book is downloaded, you can read it without a
  connection.

## Book sources

Open Shelf comes with two public-domain libraries:

- [Project Gutenberg](https://www.gutenberg.org)
- [Standard Ebooks](https://standardebooks.org)

You can add more OPDS book feeds in Settings. Add only sources that you have the
right to use.

## Plugins

Open Shelf can install plugins made for KOReader. A plugin is a folder that ends
in `.koplugin` with `_meta.lua` and `main.lua`.

1. Go to Settings and tap **Add Plugin from GitHub…**.
2. Enter a GitHub repository link (`https://github.com/user/repo`) or a direct
   link to a `.zip` file. The repository can hold a `.koplugin` folder, or keep
   `main.lua` at the top level (such as `myplugin-main/main.lua`).
3. The plugin opens. Its menu items are shown as a list. Tap one to run it.

What works: menu items and submenus, info messages, confirm boxes, input boxes,
button dialogs, text dialogs, key-value pages, a folder and file chooser
(`ui/widget/pathchooser`), HTTP downloads, JSON, URL parsing (`socket.url`),
hashes (`ffi/sha2`: MD5, SHA-1, SHA-2 and HMAC), screen size
(`Device.screen`), file access, and settings saved with `LuaSettings`. A plugin must use only the KOReader API parts above. A plugin that
draws its own full-screen screen (a widget with a custom layout) will not show
that screen. Its menu items can still run.

Only add plugins from sources that you trust. Plugins run Lua code in the app.

## Install

1. Open the [Releases](../../releases) page.
2. Download the latest `OpenShelf-<version>.ipa` file.
3. Install the IPA on your iPhone or iPad with a sideloading tool such as
   AltStore, Sideloadly or TrollStore.

The IPA is unsigned, so it needs a signing tool or a jailbroken device.

## Requirements

- iOS 8.0 or later
- iPhone or iPad (armv7 and arm64)
- Internet connection to search and download books

On iOS 8 the reader uses the older web view. On iOS 9 and later it uses WKWebView.

## Version

Current version: 1.10

---

Made by [thekingofnamibia](https://github.com/thekingofnamibia).
