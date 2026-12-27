Undertow 1.0.2 fixes the scrambled small icon and missing Dock artwork in 1.0.1.

- Rebuilt the icon with Apple’s icon compiler and set the Dock icon explicitly at launch.
- Verified the installed app through the macOS icon service at 16, 32, 64, 128, and 256 pixels.
- Display shortcuts, saved favorites, and timing settings are unchanged.

Quit Undertow, extract **Undertow-1.0.2-macOS.zip**, and replace Undertow.app in Applications. If a pinned Dock shortcut still shows an old icon, remove that shortcut and drag the updated app back to the Dock.

Requires macOS 13 or later on Intel or Apple silicon. This build is ad hoc signed and has no Apple notarization.
