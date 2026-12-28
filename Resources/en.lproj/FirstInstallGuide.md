# SayAll First-Install Guide

## Requirements

- Apple Silicon Mac
- macOS 14 or later
- Xiaomi Bluetooth Remote 2 Pro

After opening `SayAll-<version>.dmg`, double-click the only `Install SayAll.pkg`. The installer places SayAll.app in Applications and checks the compatible microphone. New installations use SayAll. A healthy existing MiRemoteV 2ch is kept in place. Repairs and updates keep its old name. Installation stops if the name cannot be determined safely. The installer then restarts the system audio service and launches SayAll for the current desktop user. The installer also shows the same privacy policy as the official website after the Introduction; installation continues only after that system confirmation.

Advanced users who need only the app and already use another loopback device such as BlackHole 2ch can download the app-only ZIP from the same Release.

If the driver was uninstalled or is missing, reinstallation uses SayAll. Old naming records and receipts do not restore the old name.

Allow Bluetooth access when SayAll first launches. To customize remote buttons, also grant Input Monitoring and Accessibility in the **Permissions** page. macOS 27.0–27.2 shows Accessibility as Device Control and Data Access, and macOS 27.3 and later shows it as System & App Protection Override; the app displays the matching name and steps for your macOS version.
