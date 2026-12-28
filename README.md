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

## What it does

- **Finds what an app left on your Mac:** data, caches, temporary files, preferences, logs, crash reports, login and background items, terminal commands, Homebrew records, installer receipts and privacy permissions.
- **Shows everything before touching anything,** with the real size on disk. APFS clones are counted once.
- **Moves items to the Trash.** "Borrar para siempre" (delete forever) removes only what that uninstall moved; the rest of your Trash is left alone.
- **Quits the app first,** including helpers running in the background.

The interface is currently in Spanish only.

## How it decides what belongs to an app

- **Checked by default:** items that carry the app's bundle identifier, that the app declares in its code signature, or that have the app's exact name and are not claimed by another installed app.
- **Listed under "Para revisar" (to review), unchecked:** items shared with another app, items from the same vendor, and hidden folders such as `~/.cursor`.
- **Never offered:** Apple's own files, or anything in Documents, Desktop or Downloads.

Every path is checked again by a separate guard (`Sources/Motor/Guardia.swift`) right before it is moved.

It does not remove Keychain passwords, Dock icons or kernel extensions.

## Build

You need macOS 14 or later and the Command Line Tools (`xcode-select --install`). Xcode is not required.

```sh
./build.sh             # builds dist/Traceless.app
./build.sh --install   # also copies it to /Applications
```

Then give Traceless **Full Disk Access** in System Settings > Privacy & Security. The build is signed ad hoc, so macOS asks for that permission again after each rebuild.

## Status

The normal uninstall flow is tested end to end with throwaway apps. The step that asks for the administrator password is tested with a simulated prompt, not yet with a real one. Try it first on an app you do not mind losing. There is no warranty.

## Tests

```sh
swift run Pruebas            # a fake Mac built in a temporary folder
swift run Pruebas --real -v  # scans your installed apps, read only
swift run Pruebas --punta    # real uninstall of a throwaway app it creates
```

## License

[MIT](LICENSE)
