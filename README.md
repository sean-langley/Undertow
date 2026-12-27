# Undertow

Undertow turns the audio playing on your Mac into live visuals for monitors and projectors. It runs offline, with three original scenes and 100 MilkDrop presets rendered by Butterchurn.

[Download Undertow for macOS](https://github.com/sean-langley/Undertow/releases/latest) · [Release notes](RELEASE.md)

## First show

1. Extract the macOS ZIP and move Undertow.app to Applications. The app requires macOS Sonoma 14.2 or later. This build is ad hoc signed and has no Apple notarization. macOS may block it on first launch.
2. Press **D** to preview a simulated beat without granting capture permission.
3. Play music in any app and press **A**. Allow **System Audio Recording Only** when prompted. If upgrading, turn off any earlier Undertow screen permission in System Settings → Privacy & Security → Screen & System Audio Recording. Reopen Undertow if prompted, then press **A** again. Protected playback may be silent.
4. Browse with the arrow keys. Press **S** to save each favorite and **V** to shuffle the set.
5. Press **M** for all displays or **F** for one. Press **Space** to black out the visuals and **Esc** to exit the show.

## Keyboard controls

| Keys | Action |
| --- | --- |
| A / D | Start or stop system audio / toggle the 120 BPM demo |
| 1 / 2 / 3 / 4 | Tide / Bloom / Drift / MilkDrop |
| ← / → / R | Previous / next / random preset |
| S / V | Toggle favorite / start or leave favorites shuffle |
| P | Toggle automatic preset changes |
| Comma / period | Shorten or extend each preset by five seconds, from 5 to 300 seconds |
| [ / ] | Decrease or increase beat sensitivity |
| − / + | Dim or brighten the image |
| C | Change palette |
| W / Shift-W | Borderless on the current screen / current and first other display |
| F / M / Esc | Single display / all displays / exit full screen |
| Space / H / Q | Blackout / toggle controls / quit |

## Audio and preferences

Undertow uses a private Core Audio tap. It needs no screen or microphone permission. It processes audio locally and saves no recordings. Favorites and timing live in `~/Library/Application Support/Undertow/`. Press **A** again to disconnect. Starting the demo or quitting also stops audio capture.

## Build

On a Mac with Xcode Command Line Tools and a recent macOS SDK, run `bash build.sh`. The script compiles both CPU architectures and writes the app and ZIP to `build/`. All runtime resources are included.

## Credits

[Butterchurn 2.6.7](https://github.com/jberg/butterchurn) and [Butterchurn Presets 2.4.7](https://github.com/jberg/butterchurn-presets) are bundled with their [renderer](Resources/butterchurn-LICENSE.txt) and [preset](Resources/butterchurn-presets-LICENSE.txt) MIT notices. Preset names include the original artist credits.
