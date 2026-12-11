# Util/Mac (AppKit only)

The AppKit half of `Vibe/Util/`, under the parent's admission test: **no feature**. The iOS mirror is `Util/iOS/`. The parent's Categories section says which categories belong here. The AppKit helpers another app could use, such as `NSImage+Util`, are in vibe-libs' `core/Graphics`. `WindowAnimation.h`, the resize timing the player and Settings windows share, is in vibe-libs' `ui/Controls`.

- **`NSDraggingImageComponent+Util`**: the text label of a drag image.
- **`NSTextField+Label`**: `labelWithFrame:`, the plain label (borderless, uneditable, clipping) every text of the main window's header and its volume control is made from. Both build their own labels from it, so neither reaches into the other.
