# Open Shelf — public-domain book downloader for iOS 10

A small native iOS app for legacy (jailbroken) iPhones and iPads on iOS 10 and later. It searches
**Project Gutenberg** (through the [Gutendex](https://gutendex.com) JSON API), shows book covers,
and downloads **EPUB** files to the device.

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

Downloaded files stay on the device in the app's `Documents/Books` folder.

## iPad support

The app is universal and runs **full screen on iPad**, not in iPhone compatibility mode:

- `UIDeviceFamily` lists iPhone and iPad; `UIRequiresFullScreen` is on, so iPadOS 10 does
  not put the app in Split View or Slide Over.
- iPad launch images are included for iPad Air (9.7 inch, 768×1024 pt, portrait and
  landscape) and iPad Pro 12.9 inch.
- iPad icons are included (`Icon-76.png`, `Icon-76@2x.png`), and iPad supports all four
  orientations while iPhone stays portrait.
- On iPad the search results and Library list sit in a centred 760 pt column, and the book
  screen uses a centred 700 pt column with a larger cover and larger text. This holds in
  portrait and landscape. iPhone layout is unchanged.

So an iPad Air on iOS 10.3.3 gets the native iPad layout at full screen size, with the same
app icon and launch image.

## Requirements

- iPhone or iPad on **iOS 10.0 – 12.x** (32-bit armv7 and 64-bit arm64 builds are included).
  iOS 10 was the last release for 32-bit devices such as the iPhone 5 and 5c; the iPad Air
  and later iPads use arm64.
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
- the app icon files are inside the bundle, including the iPad `Icon-76@2x.png`;
- the iPad launch images `Launch-768x1024@2x.png` and `Launch-1024x768@2x.png` are inside;
- `UIDeviceFamily` has both 1 (iPhone) and 2 (iPad);
- the iPad orientation list and iPad icon keys are in `Info.plist`, and `UIRequiresFullScreen` is true.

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

## Install on the jailbroken iPhone or iPad

1. Copy `OpenShelf.ipa` to the device (AirDrop, iCloud Drive, email, or `scp`).
2. Make sure **AppSync Unified** is installed from your package manager (Cydia/Sileo/Zebra).
3. In **Filza**, tap `OpenShelf.ipa` and choose **Install**, or over SSH run:
   `appinst OpenShelf.ipa`
4. The app **Open Shelf** appears on the Home Screen.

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
  Info.plist             bundle metadata, iPad support, icons, launch images
  Resources/             generated icon and launch image PNGs (iPhone and iPad)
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
