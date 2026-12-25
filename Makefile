# Legacy iOS build: iOS 8.0+ (the oldest target the iOS 10.3 SDK allows),
# 32-bit armv7 and 64-bit arm64.
# The GitHub Actions workflow pins Xcode 16.4 because newer Xcode
# toolchains removed the classic linker that 32-bit apps need.
TARGET = iphone:clang:10.3:8.0
ARCHS = armv7 arm64
PACKAGE_FORMAT = ipa

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = OpenShelf
OpenShelf_FILES = OpenShelf/main.m \
	OpenShelf/AppDelegate.m \
	OpenShelf/GBBook.m \
	OpenShelf/GBClient.m \
	OpenShelf/BookCell.m \
	OpenShelf/DownloadStore.m \
	OpenShelf/SearchViewController.m \
	OpenShelf/DetailViewController.m \
	OpenShelf/LibraryViewController.m \
	OpenShelf/EPUBReader.m \
	OpenShelf/ReaderViewController.m \
	OpenShelf/SettingsViewController.m \
	OpenShelf/SourceStore.m \
	OpenShelf/LuaEngine.m \
	OpenShelf/PluginStore.m \
	OpenShelf/ZipArchive.m \
	OpenShelf/PluginMenuViewController.m \
	$(wildcard OpenShelf/Lua/*.c)
OpenShelf_FRAMEWORKS = UIKit Foundation CoreGraphics WebKit QuartzCore
OpenShelf_LIBRARIES = z
OpenShelf_CFLAGS = -fobjc-arc -Wall -Wno-deprecated-declarations -Wno-empty-body -Wno-unused-variable -Wno-unused-but-set-variable -Wno-sign-compare
# Clang modules do not work with the old iPhoneOS 10.3 SDK headers.
OpenShelf_USE_MODULES = 0
OpenShelf_INSTALL_PATH = /Applications
OpenShelf_RESOURCE_FILES = \
	OpenShelf/Info.plist \
	OpenShelf/Resources/Icon-29.png \
	OpenShelf/Resources/Icon-29@2x.png \
	OpenShelf/Resources/Icon-29@3x.png \
	OpenShelf/Resources/Icon-40.png \
	OpenShelf/Resources/Icon-40@2x.png \
	OpenShelf/Resources/Icon-40@3x.png \
	OpenShelf/Resources/Icon-60.png \
	OpenShelf/Resources/Icon-60@2x.png \
	OpenShelf/Resources/Icon-60@3x.png \
	OpenShelf/Resources/Icon-76.png \
	OpenShelf/Resources/Icon-76@2x.png \
	OpenShelf/Resources/Launch-320x480.png \
	OpenShelf/Resources/Launch-320x568@2x.png \
	OpenShelf/Resources/Launch-375x667@2x.png \
	OpenShelf/Resources/Launch-414x736@3x.png \
	OpenShelf/Resources/Launch-375x812@3x.png \
	OpenShelf/Resources/Launch-414x896@3x.png \
	OpenShelf/Resources/Launch-768x1024@2x.png \
	OpenShelf/Resources/Launch-1024x768@2x.png \
	OpenShelf/Resources/Launch-1024x1366@2x.png \
	OpenShelf/Resources/Launch-1366x1024@2x.png \
	OpenShelf/koreader.lua

include $(THEOS_MAKE_PATH)/application.mk
