# Kodama macOS App Resources

This package contains Xcode-ready assets for the Kodama macOS menu-bar application.

## Included

- `Assets.xcassets/AppIcon.appiconset`: full macOS application icon at all standard 1x/2x sizes (16, 32, 128, 256 and 512 pt).
- `Assets.xcassets/KodamaStatus.imageset`: monochrome black silhouette with transparent cut-outs, marked as a template image for automatic light/dark tinting.
- `Assets.xcassets/KodamaMonochrome.imageset`: larger reusable monochrome symbol.
- `Assets.xcassets/KodamaColor.imageset`: full-colour icon for About/settings screens.
- `Source/KodamaStatus.svg`: vector source for the monochrome menu-bar symbol.
- `Source/*Master-1024.png`: 1024 px master PNGs.
- `Previews/`: app icon and light/dark menu-bar previews.
- `Examples/`: SwiftUI MenuBarExtra and Info.plist examples.

## Add to Xcode

1. Drag `Assets.xcassets` into your Xcode project. Select **Copy items if needed** if prompted.
2. In the app target's **General → App Icons and Launch Screen**, set the App Icon to `AppIcon`.
3. Ensure `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon`.
4. For a menu-bar-only app, set `LSUIElement = YES` in the app Info.plist. This suppresses the Dock icon; it is not required if the app should also appear in the Dock.
5. Use the `KodamaStatus` image set in `MenuBarExtra` with `.renderingMode(.template)`.

## SwiftUI example

```swift
MenuBarExtra {
    MenuPanelView()
} label: {
    Image("KodamaStatus")
        .renderingMode(.template)
        .resizable()
        .aspectRatio(contentMode: .fit)
        .frame(width: 18, height: 18)
        .accessibilityLabel("Kodama")
}
.menuBarExtraStyle(.window)
```

The menu-bar icon is designed as a **template image**: its shape comes from alpha, not from its black RGB colour. SwiftUI/macOS applies the appropriate foreground tint for light and dark appearances. Do not hard-code a black foreground style if automatic appearance adaptation is desired.

## Notes

- The colour AppIcon uses the previously selected Kodama night-forest artwork. macOS applies its icon shape/mask at presentation time.
- The menu-bar glyph uses the latest solid-black Kodama silhouette with transparent eye/nose/leaf cut-outs.
- The app icon is raster artwork; the menu-bar glyph has both PNG scale variants and an SVG source.
- No signing identity, provisioning profile, or app-specific entitlements are included. Those belong to the application target and release pipeline.
