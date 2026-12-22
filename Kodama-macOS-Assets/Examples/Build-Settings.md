# Xcode Build Settings

For the app target, configure:

- **Assets Catalog App Icon Set Name** (`ASSETCATALOG_COMPILER_APPICON_NAME`): `AppIcon`
- **Deployment Target**: macOS 14.0 or later
- **Generate Info.plist File**: either keep Xcode-generated Info.plist and add the keys below, or use a checked-in Info.plist.
- **Application is agent (UIElement)** (`LSUIElement`): `YES` for a menu-bar-only app without a Dock icon.
- **Bundle Identifier**: choose your own reverse-DNS identifier.

The included menu-bar image set is named `KodamaStatus`. Use it with `.renderingMode(.template)` so macOS can tint it for light/dark menu bars.
