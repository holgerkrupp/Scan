# Scan: Integration definitions

Treat USB and network discovery, OCR and saving as distinct stages. Keep hardware and file access narrow and use synthetic documents in diagnostics.

## Capability evidence

These are declarations, not proof of provisioning, runtime success, App Review approval or production availability.

- [Scan.entitlements](../Scan/Scan.entitlements)

Observed entitlement keys include `com.apple.security.app-sandbox`, `com.apple.security.device.usb`, `com.apple.security.files.bookmarks.app-scope`, `com.apple.security.files.user-selected.read-write`, `com.apple.security.network.client`, `com.apple.security.network.server`.

## Existing integration contracts

- [agentic.md](../agentic.md)

## Definition required for a new integration

Record the user entry point; supported target and build type; input/output and data owner; permissions, secrets and retention; whether the action reads or writes; denial, offline and cancellation behavior; and an automated and real-device or service validation step as applicable. Never place secrets or personal fixture data in documentation. Treat App Intents, Shortcuts, MCP, widgets, Handoff and deep links as opt-in work, not requirements or enabled features.
