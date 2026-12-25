# Open Shelf — public-domain book downloader for iOS 10

A small native iOS app for legacy (jailbroken) iPhones on iOS 10 and later. It searches
**Project Gutenberg** (through the [Gutendex](https://gutendex.com) JSON API), shows book covers,
and downloads **EPUB** files to the phone.

Every book comes from Project Gutenberg, so every book is in the public domain (free to read,
copy and share — no account, no payment, no copyright). The app has no Z-Library or other
copyrighted-book source.

## What it does

- **Search** tab: search by title, author or keyword. Results show cover, title, author,
  language and download count. "Load more results" fetches the next page.
- **Book** screen: larger cover, details and one button:
  - **Download EPUB** saves the file to the app's Library and checks that it is a real EPUB.
  - **Open EPUB** opens the iOS share sheet, where you can open the file in an installed
    EPUB reader (iBooks, MapleRead, KyBook, etc.) or send it to another app.
  - **Remove Download** deletes the file.
- **Library** tab: all downloaded books with file size. Tap to open in another app;
  swipe left to delete.
- No login. No tracking. No third-party libraries. No analytics.

Downloaded files stay on the phone in the app's `Documents/Books` folder.

## Requirements

- iPhone on **iOS 10.0 – 12.x** (32-bit armv7 and 64-bit arm64 builds are included).
  iOS 10 was the last release for 32-bit devices such as the iPhone 5 and 5c.
- A **jailbroken** device (to install the unsigned IPA).
- To build: macOS with Xcode 16.4 + Theos, or GitHub Actions (the included workflow).

## Build

### GitHub Actions (no Mac needed)

Push this folder to a GitHub repository, open **Actions → iOS build → Run workflow**, wait for
the green run, then download the artifact **OpenShelf-unsigned-ipa** and unzip it. You get
`OpenShelf.ipa`.

The workflow runs on `macos-15` with Xcode 16.4, installs Theos, downloads the official
Xcode 8.3.3 `iPhoneOS10.3.sdk` from [itsMaz1n/ios-sdk](https://github.com/itsMaz1n/ios-sdk),
builds, and checks:
- the binary contains both `armv7` and `arm64`;
- `MinimumOSVersion` is `10.0`;
- the app icon files are inside the bundle.

Xcode 16.4 is pinned on purpose: Xcode 27 removed `ld-classic`, which legacy 32-bit binaries
need.

### On a Mac

```bash
brew install ldid xz
# Install Theos as described at https://theos.dev/docs/installation-macos
# Put the iPhoneOS10.3.sdk from https://github.com/itsMaz1n/ios-sdk in $THEOS/sdks/
export THEOS=~/theos
sh ./build_ipa.sh
```

## Install on the jailbroken iPhone

1. Copy `OpenShelf.ipa` to the phone (AirDrop, iCloud Drive, email, or `scp`).
2. Make sure **AppSync Unified** is installed from your package manager (Cydia/Sileo/Zebra).
3. In **Filza**, tap `OpenShelf.ipa` and choose **Install**, or over SSH run:
   `appinst OpenShelf.ipa`
4. The app **Open Shelf** appears on the Home Screen with the name Open Shelf.

Alternatively, unzip the IPA and copy `Payload/OpenShelf.app` to `/Applications/` with Filza.

After installing, open **Settings → General → VPN & Device Management** and trust your
certificate only if iOS asks for it (unsigned jailbreak installs normally do not).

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
  Info.plist             bundle metadata, icons, launch images
  Resources/             generated icon and launch image PNGs
assets/icon-1024.png     source icon
scripts/make_assets.py   regenerates icon and launch images with Pillow
Makefile                 Theos build (iOS 10.0, armv7 + arm64)
build_ipa.sh             builds, packages and validates OpenShelf.ipa
.github/workflows/ios.yml  GitHub Actions build
control                  package metadata
```

## Limits

- The app downloads books only. It has no built-in EPUB reader; it hands the file to an
  installed reader through the iOS share sheet. Without an EPUB reader app, install one first.
- Search and downloads need an internet connection. If Gutendex is down or changes its API,
  search stops working until `GBClient.m` is updated. Project Gutenberg files are downloaded
  directly from `gutenberg.org`.
- Project Gutenberg is public domain under United States law. Local copyright rules can differ
  in other countries; check your local law before downloading a specific book.
- This project is not affiliated with Project Gutenberg or Gutendex.
