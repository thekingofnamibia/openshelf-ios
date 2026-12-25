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
  cache and add your own book sources.
- **Your own sources.** Add any OPDS book feed by URL in Settings. Its books show
  up in search and on the home screen. If the feed supports OpenSearch, search
  works on it. You can also put `{query}` in the URL to set the search address.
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

Current version: 1.7

---

Made by [thekingofnamibia](https://github.com/thekingofnamibia).
