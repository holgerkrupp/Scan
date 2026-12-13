# Scan: Platform support

**Repository type:** Native app.

Native macOS application; scanner model support is hardware-specific, not equivalent to Mac OS build support.

## Build settings observed in source

These are values found in checked-in configurations, not a release matrix. They can differ by target/configuration. Use the actual build settings for the app, extension, package or test under change.

- [project.pbxproj](../Scan.xcodeproj/project.pbxproj): `SDKROOT = macosx`, `MACOSX_DEPLOYMENT_TARGET = 26.4`.

## Source of truth

- [Shared.xcconfig](../Config/Shared.xcconfig)
- [project.pbxproj](../Scan.xcodeproj/project.pbxproj)
- [Scan.xcscheme](../Scan.xcodeproj/xcshareddata/xcschemes/Scan.xcscheme)
- [README.md](../README.md)

Do not raise or lower minimum versions, add device families, or imply shipping support as part of a documentation-only change. Gate newer APIs by availability when needed and test a fallback on the oldest supported destination. Only mark an integration supported after checking the relevant target and runtime.
