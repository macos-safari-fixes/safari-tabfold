# TabFold for Safari

A local Mac menu bar app that folds the other groups in Safari’s Tab Groups sidebar when you select a different group. It leaves the new group as you found it unless you enable **Also Expand Selected Group**. Switching tabs inside a group or expanding an inactive group to peek at it does not trigger a fold.

## Download

[Download TabFold for macOS](https://github.com/macos-safari-fixes/safari-tabfold/releases/latest/download/TabFold-macOS.zip) · [Release notes and checksum](https://github.com/macos-safari-fixes/safari-tabfold/releases/latest)

The ZIP contains a universal app for Apple silicon and Intel Macs running macOS 13 or later. Unzip it and follow **Set up** below. The app is signed locally without Apple notarization. If macOS blocks the download, you can build it from the source here.

## Build

Use macOS 13 or later with the Apple Command Line Tools. Run these commands from the repository root.

```sh
bash test.sh
bash build.sh
```

The build uses the Mac’s native architecture and writes `build/TabFold.app`. It signs the app locally and needs no third-party dependencies. For a universal build, use `UNIVERSAL=1 bash build.sh`. A rebuild may require you to grant Accessibility access again.

## Set up

1. Move **TabFold.app** to Applications, then open it. Look for a sidebar icon in the menu bar, or a circled exclamation mark if access is pending.
2. Choose **Set Up Accessibility**. In **System Settings → Privacy & Security → Accessibility**, enable TabFold. If it’s missing, use **+** to select the app you just moved. This is a broad macOS permission. Grant it only if you trust the app. You can revoke it there at any time.
3. In Safari, show the sidebar with **Shift–Command–L** if it is hidden. Return to the main sidebar with the list of Tab Groups. If disclosure arrows are unavailable, check the group’s context menu for **Show Tabs in Sidebar**.
4. Expand two groups. Select a tab in one, wait for the TabFold menu to show **Watching … groups**, then select the other group. The first group should fold without moving the pointer or closing a tab. The first observation of any window is a baseline.

## Menu bar

- **Collapse Other Groups Now** runs on the current Safari window even before the first switch. Keep Safari frontmost.
- **Also Expand Selected Group** opens the active group on a switch or a manual fold.
- **Pause TabFold** stops monitoring. Resume takes a fresh baseline.
- **Open at Login** is optional and off by default. Move the app to Applications first.
- **Copy Sidebar Diagnostics** copies the last scan’s structural information to the clipboard. It includes app and OS versions, control types, counts, row positions, selection and disclosure states. It omits tab titles, group names, and URLs.
- To remove the app, turn off **Open at Login** if enabled, quit TabFold, revoke Accessibility access and remove the app.

## Scope and troubleshooting

TabFold checks Safari’s frontmost window about every 350 ms while Safari is active. It waits for selections to settle and skips ambiguous or unsupported views. It uses the regular Tab Groups sidebar, separate from Safari’s vertical tab strip and automatically generated topics. It does not open a hidden sidebar. It recognizes English and German labels and tries to match the system locale using Safari’s installed strings.

If nothing happens, check the two status lines in the menu. Verify that TabFold has Accessibility permission and reopen it if needed. With Safari active, try **Collapse Other Groups Now**. If Safari exposes a different sidebar structure, copy diagnostics with the group list visible. A switch can be missed when the sidebar is hidden or several groups are selected rapidly. A reorder or deletion can change the active group’s position and count as a switch.

## How it works

Safari lacks the [WebExtensions tabGroups API](https://developer.mozilla.org/en-US/docs/Mozilla/Add-ons/WebExtensions/API/tabGroups). TabFold uses [macOS Accessibility](https://developer.apple.com/documentation/applicationservices/kaxdisclosingattribute). It looks for the selected outline row or its enclosing group and can also use the group picker label. It requests a disclosure state change directly. A read-only control can instead receive the Accessibility press action on its disclosure triangle. The app never synthesizes mouse events, moves the cursor, types shortcuts, presses a row or invokes a close command.

The app processes Safari UI labels locally in memory. It skips web content, does not access Safari databases and has no network or telemetry code. It stores only the expand preference and uses the system login item service if enabled. [Apple’s guide to Accessibility permissions](https://support.apple.com/guide/mac-help/allow-accessibility-apps-to-access-your-mac-mh43185/mac) explains the scope of the permission.

## Tests

The test suite exercises simulated Accessibility trees, group switching, disclosure and diagnostic redaction. It does not control a live Safari window. The sidebar structure can vary by Safari version and language.

[MIT license](LICENSE)
