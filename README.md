# SelectCopy

A Swift menu bar utility for macOS. Drag to select text and pause briefly to copy it. Hold Option to skip a selection. Paste with Command-V.

![Animated demo showing text copied by dragging, then pasted by clicking the scroll wheel at the focused cursor](media/selectcopy.gif)

[Download the 8-second demo (MP4)](https://github.com/eusrzero1/SelectCopy-macOS/raw/refs/heads/main/media/selectcopy.mp4) · Enable **Middle-Click Paste** in the menu bar to try it.

## Install SelectCopy 1.3

[Download the source ZIP](https://github.com/eusrzero1/SelectCopy-macOS/archive/refs/heads/main.zip) · macOS 13 or later · Apple silicon and Intel

### Build on your Mac

1. Unzip the source in **Downloads**. Review [the build script](build.sh) and [the Swift source](SelectCopy.swift) before running them.
2. If you need Apple’s Command Line Tools, run `xcode-select --install` in Terminal and finish the installation.
3. Run the following in Terminal. If you renamed the extracted folder, adjust the path first.

```sh
cd ~/Downloads/SelectCopy-macOS-main && sh build.sh && open build
```

The script compiles for your Mac, signs the app locally and runs basic checks. Finder opens the build folder when the checks pass. For a build containing both architectures, use `sh build.sh --universal`.

### Set up SelectCopy

1. Quit any older copy. Drag **SelectCopy.app** into **Applications** and open it from there.
2. In **System Settings → Privacy & Security**, allow SelectCopy under **Accessibility** or **Device Control and Data Access**. This lets it read selections and send shortcuts. Quit and reopen if needed. After rebuilding, you may need to remove and re-add the app there.
3. To paste with a mouse wheel, enable **Middle-Click Paste** in the menu bar on each Mac. Trackpad users can paste with **Command-V**.
4. Try it in TextEdit. Drag across a sentence, wait for **Copied**, click a blank line and press the scroll wheel or Command-V.

## How it works

SelectCopy listens for mouse-down and mouse-up events. After a drag of at least three points, it waits 350 milliseconds and asks the focused control for selected text. If unavailable, it checks for an enabled Command-C menu item before sending the shortcut. That fallback can copy other selected content, including files. Exclude apps where this would be inconvenient.

The menu lets you pause, exclude apps, enable launch at login, or clear the last ten copies held in memory. Recognized secure fields are skipped. Avoid selecting secrets while enabled. Clipboard managers and Universal Clipboard may retain or sync copied text.

## Optional middle-click paste

Turn on Middle-Click Paste from the menu bar. Place the text cursor first, then click the scroll wheel to paste at the focused cursor. Option preserves normal middle click. Pause and app exclusions apply to both features. Middle drags of three points or more pass through. Enter is unchanged.
