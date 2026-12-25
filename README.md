# Open Shelf

A native iOS app for legacy jailbroken iPhones and iPads on iOS 10 and later. It searches
**Project Gutenberg** and downloads **EPUB** books to the device.

Every book comes from Project Gutenberg, so every book is in the public domain: free to read,
copy and share. There is no account, no payment and no copyrighted-book source.

## Features

- **Search** tab: search by title, author or keyword. Results show cover, title, author,
  language and download count. "Load more results" fetches the next page.
- **Book** screen: larger cover, details, and one main button.
  - **Download EPUB** saves the file to the app's Library and checks that it is a real EPUB.
  - **Open EPUB** opens the iOS share sheet, so the book can be opened in an installed EPUB
    reader or sent to another app.
  - **Remove Download** deletes the file.
- **Library** tab: all downloaded books with file size. Tap to open in another app;
  swipe left to delete.
- No login. No tracking. No analytics. No third-party libraries.
- Downloads stay in the app's `Documents/Books` folder.

## iPad

The app is universal and runs full screen on iPad, not in iPhone compatibility mode.

- iPhone and iPad are both listed as supported devices, and full-screen mode is required,
  so the app does not run in Split View or Slide Over on iOS 10.
- iPad supports portrait, upside down, landscape left and landscape right. iPhone is portrait.
- iPad icons and launch images are included for iPad Air (9.7 inch) and iPad Pro 12.9 inch.
- On iPad, the Search and Library lists sit in a centred 760 pt column, and the Book screen
  uses a centred 700 pt column with a larger cover and larger text. This holds in portrait
  and landscape.
- A 32-bit `armv7` and 64-bit `arm64` binary is included. The iPad Air uses `arm64`.

## Requirements

- iPhone or iPad on iOS 10.0 – 12.x.
- A jailbroken device.

## Sources

- Book data: [Gutendex](https://gutendex.com), a JSON interface to Project Gutenberg.
- EPUB files and covers: [Project Gutenberg](https://www.gutenberg.org).

## Limits

- The app downloads books only. It has no built-in EPUB reader; it hands the file to an
  installed reader app through the iOS share sheet.
- Search and downloads need an internet connection. If Gutendex is down or changes its API,
  search stops working until `GBClient.m` is updated.
- Project Gutenberg is public domain under United States law. Local copyright rules can
  differ in other countries; check local law before downloading a specific book.
- Not affiliated with Project Gutenberg or Gutendex.

## Files

```
OpenShelf/               app source (Objective-C, UIKit, ARC, no storyboards)
  AppDelegate.m          tab bar, window, tab icons
  SearchViewController.m search bar, results list, paging
  DetailViewController.m book details, download, open, remove
  LibraryViewController.m downloaded books
  GBClient.m             Gutendex HTTP client
  GBBook.m               book model
  BookCell.m             result cell with async cover loading
  DownloadStore.m        Documents/Books storage and EPUB check
  Style.h                shared colours
  Info.plist             bundle metadata, iPhone + iPad support, icons, launch images
  Resources/             generated icon and launch image PNGs (iPhone and iPad)
assets/icon-1024.png     source icon
scripts/make_assets.py   regenerates icon and launch images with Pillow
Makefile                 Theos build (iOS 10.0, armv7 + arm64)
build_ipa.sh             builds, packages and validates OpenShelf.ipa
.github/workflows/ios.yml  GitHub Actions build
control                  package metadata
```
