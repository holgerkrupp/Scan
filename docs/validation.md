# Scan: Validation guide

## First checks

A simulator cannot validate scanners. Track clean Mac launch, USB and Wi-Fi, native/device button, duplex/OCR, and export per tested hardware.

- Discover schemes with `xcodebuild -list -project 'Scan.xcodeproj'` on macOS, then build/test the actual affected scheme and destination. Treat a generic compile as different from a device test.
- Checked-in schemes: [Scan](../Scan.xcodeproj/xcshareddata/xcschemes/Scan.xcscheme).
- Repository workflows: [update_compatibility.yml](../.github/workflows/update_compatibility.yml).

## Record results

For app or host changes, record the commit, toolchain, scheme/configuration, OS/device, the path tested and whether it passed. Test a representative permission/denial or offline path when the change crosses that boundary. Consider compact width, resizing, VoiceOver, keyboard and localization as appropriate to the surface. Mark simulator-only, unsigned and synthetic checks separately; do not report real hardware, paid transactions or production services as verified unless tested.
