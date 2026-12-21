# SelectCopy

A Swift menu bar utility for macOS. Drag to select text and pause briefly to copy it. Hold Option to skip a selection. Paste with Command-V.

## Build and run

On macOS 13 or later with Apple Command Line Tools installed, run these commands from the repository folder.

```sh
sh build.sh
open build/SelectCopy.app
```

The script builds and signs the app locally and runs basic checks. Grant SelectCopy access under System Settings → Privacy & Security → Device Control and Data Access (Accessibility on earlier versions). This permission allows the app to read and control other apps. Rebuilding can require removing and adding the permission again.

## How it works

SelectCopy listens for mouse-down and mouse-up events. After a drag of at least three points, it waits 350 milliseconds and asks the focused control for selected text. If unavailable, it checks for an enabled Command-C menu item before sending the shortcut. That fallback can copy other selected content, including files. Exclude apps where this would be inconvenient.

The menu lets you pause, exclude apps, enable launch at login, or clear the last ten copies held in memory. Recognized secure fields are skipped. Avoid selecting secrets while enabled. Clipboard managers and Universal Clipboard may retain or sync copied text.
