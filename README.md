<p align="center">
  <img src="docs/icon.png" width="128" alt="Traceless icon">
</p>

<h1 align="center">Traceless</h1>

<p align="center">
  An open source uninstaller for macOS.<br>
  Remove an app together with everything it left behind.
</p>

<p align="center">
  <img src="docs/detail.png" width="700" alt="Traceless listing the files that belong to a sample app, grouped by type, with their sizes">
</p>

## Install

1. Download **Traceless.zip** from the [latest release](https://github.com/aleinanalytics/traceless/releases/latest) and open it.
2. Drag **Traceless** to your Applications folder and open it. macOS blocks it the first time, because the app is not signed with a paid Apple developer account. Close the warning.
3. Go to **System Settings > Privacy & Security**, scroll down to Security, and click **Open Anyway**. The button is there for about an hour after the blocked attempt. macOS asks for your password.
4. In the same place, give Traceless **Full Disk Access**, then open it again. Without it, macOS hides some folders from the app.

Requires macOS 14 or later, on Apple silicon or Intel. The Intel version is tested under Rosetta, not yet on an Intel Mac. If you would rather not run a download that Apple has not checked, [build it yourself](#build).

## What it does

- **Finds what an app left on your Mac:** data, caches, temporary files, preferences, logs, crash reports, login and background items, terminal commands, Homebrew records, installer receipts and privacy permissions.
- **Shows everything before touching anything,** with the real size on disk. APFS clones are counted once.
- **Moves items to the Trash.** "Delete Forever" removes only what that uninstall moved; the rest of your Trash is left alone.
- **Cleans up after apps you already deleted.** The Leftovers tab lists apps that are gone but still have files on your Mac.
- **Quits the app first,** including helpers running in the background.
- **English and Spanish,** following the language of your Mac.

## How it decides what belongs to an app

- **Checked by default:** items that carry the app's bundle identifier, that the app declares in its code signature, or that have the app's exact name and are not claimed by another installed app.
- **Listed under "To review", unchecked:** items shared with another app, items from the same vendor, and hidden folders such as `~/.cursor`.
- **Never offered:** Apple's own files, or anything in Documents, Desktop or Downloads.

### Leftovers

An app counts as uninstalled only if its bundle identifier shows up where macOS stores app data and the app itself is nowhere to be found: not in Applications, not on another connected drive, not running. The search is repeated right before anything is moved.

- Files that match only by name start unchecked, except for a short list of well-known apps.
- If a terminal command has the same name, such as `codex`, everything starts unchecked, because the command may use the same files.
- If you still have another app from the same vendor, the leftover is not listed, except for well-known apps.
- An app on a disconnected drive looks uninstalled. Connect the drive first.

Every path is checked again by a separate guard (`Sources/Motor/Guardia.swift`) right before it is moved.

It does not remove Keychain passwords, Dock icons or kernel extensions.

## Build

You need macOS 14 or later and the Command Line Tools (`xcode-select --install`). Xcode is not required.

```sh
./build.sh             # builds dist/Traceless.app
./build.sh --install   # also copies it to /Applications
./build.sh --release   # Apple silicon and Intel, plus dist/Traceless.zip
```

Then give Traceless **Full Disk Access** in System Settings > Privacy & Security. The build is signed ad hoc, so macOS asks for that permission again after each rebuild.

## Status

The normal uninstall flow is tested end to end with throwaway apps. The step that asks for the administrator password is tested with a simulated prompt, not yet with a real one. Try it first on an app you do not mind losing. There is no warranty.

## Tests

```sh
swift run Pruebas            # a fake Mac built in a temporary folder
swift run Pruebas --real -v  # scans your installed apps, read only
swift run Pruebas --restos   # lists leftovers of uninstalled apps, read only
swift run Pruebas --punta    # real uninstall of a throwaway app it creates
```

## License

[MIT](LICENSE)
