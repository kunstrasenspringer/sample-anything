# Sample Anything

A macOS menu bar app that records whatever your Mac is playing. Requires macOS 14.4 or later and Xcode to build.

<img src="docs/screenshot.png" width="320" alt="The Sample Anything panel: source picker, Record and Save Last 30 Seconds buttons, and a list of samples">

    ./build.sh             # builds build/Sample Anything.app
    ./build.sh --install   # also copies it to /Applications

- **Choose what to record:** "Record from" is set to All Apps, or pick one app that is using audio.
  This also applies to the last 30 seconds. All sound in a browser counts as one app, whichever tab it is from.
- **Record:** click the menu bar icon, then Record, or press ⌃⌥⌘R in any app.
- **Stop:** click the menu bar icon or press ⌃⌥⌘R again. Right-click opens the panel without stopping.
- **Save the last 30 seconds:** click Save Last 30 Seconds in the panel, or press ⌃⌥⌘S in any app.
  For this the app listens all the time, but holds the sound in memory only. Untick "Keep last 30 seconds" to turn it off.
- **Start at login:** tick the box in the panel. Install the app to /Applications first, so macOS opens that copy.
- **Use a sample:** drag it from the panel into Finder or a music app. Files are in `~/Music/Sample Anything`.

Sound is captured with a Core Audio process tap, before it reaches the output device, so speakers,
headphones and Bluetooth all work, and you can switch between them while recording.

The app is ad-hoc signed by default, so macOS can ask for the recording permission again after a rebuild.
Set `SIGN_IDENTITY` to a code signing identity to avoid that. If samples are silent, check
System Settings → Privacy & Security → Screen & System Audio Recording.

The icon is drawn by `make-icon.swift`; run `swift make-icon.swift` after changing it, then rebuild.

## License

[MIT](LICENSE)
