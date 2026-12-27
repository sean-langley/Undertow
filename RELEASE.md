Undertow 1.0.3 follows system audio using a private Core Audio tap. It no longer uses ScreenCaptureKit or needs access to your screen or microphone. Audio stays on your Mac and is never saved.

## Updating from an earlier version

1. Quit Undertow and replace it in Applications with the copy from **Undertow-1.0.3-macOS.zip**.
2. In System Settings → Privacy & Security → Screen & System Audio Recording, turn off any old screen access for Undertow. Enable **System Audio Recording Only** for the new app.
3. Press **A** to start listening and again to stop. Pressing **D** disconnects capture and switches to the demo.

**Requires macOS Sonoma 14.2 or later** on Intel or Apple silicon. For macOS 13 through 14.1, use [1.0.2](https://github.com/sean-langley/Undertow/releases/tag/v1.0.2), which requires the broader recording permission.

Favorites, timing, and display controls are unchanged. Protected playback may be silent. The app is ad hoc signed and has no Apple notarization.
