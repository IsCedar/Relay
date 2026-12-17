# Changelog

All notable changes to Relay are recorded here. Versions follow
[Semantic Versioning](https://semver.org).

## [Unreleased]

## [0.6.0] - 2026-12-17

### Added

- Settings are grouped into General, Mirror, Controls and Files. New
  options choose the video quality and frame rate, make the right
  button touch and hold instead of going back, pick the Mac folder for
  files from the phone, keep received files on the phone in a
  Sent to Mac folder instead of deleting them, and show the Send to Mac
  hint again. Keep on top is also available in settings.
- An app icon.
- An English interface. Relay follows the Mac's language, using
  Simplified Chinese only when the Mac prefers it, and a Language
  setting switches between the two.

### Changed

- The phone folder for sending files to the Mac is now
  Download/Relay/Send to Mac in every language, and files kept after
  reaching the Mac go to its Sent to Mac subfolder.

## [0.5.0] - 2026-12-16

### Added

- Pinch on the trackpad to zoom on the phone, as two fingers would on
  its screen.

### Changed

- A two-finger swipe moves the phone's touch the way the fingers move,
  whatever the Mac's scrolling direction, and the phone decides how its
  content responds. The scroll direction settings are removed.

## [0.4.0] - 2026-12-16

### Added

- While mirroring, files placed in the phone's Download/Relay/发到 Mac
  folder move to Downloads/Relay on the Mac and are removed from the
  phone. A banner and an onboarding page introduce the folder.

## [0.3.0] - 2026-12-15

### Added

- Drop files, folders, or photos and videos from Photos on the mirror
  to send them to the phone's Download/Relay folder, with a progress
  banner that can cancel the transfer or open the folder on the phone.
  Existing files on the phone are never overwritten.

## [0.2.0] - 2026-12-14

### Added

- Relay opens in a single phone-shaped window that hosts guided setup,
  connection management, the pause screen and the mirror.
- First launch walks through enabling USB debugging, plugging in and
  trusting the Mac, and handing control between the Mac and the phone.
- The window resizes freely at the phone's aspect ratio. Its frame and
  title bar appear when the pointer rests above the screen, with
  recents, home, back, a best size that matches the phone's physical
  size, and keep on top.

### Changed

- Taking control back from the phone always requires Touch ID or the
  Mac password, including after stopping the mirror or relaunching
  Relay.

### Removed

- Per-phone window placement and the separate setup window.

## [0.1.0] - 2026-12-14

### Added

- Mirror an Android phone into a Mac window over USB or Wi-Fi.
- Keyboard, mouse and trackpad input, phone audio on the Mac, and
  copied text synced to the Mac clipboard.
- The phone display stays off while the Mac is in control. Pressing a
  volume key twice on the phone hands control back, and resuming on
  the Mac requires the Mac password or Touch ID.

[Unreleased]: https://github.com/IsCedar/Relay/compare/v0.6.0...HEAD
[0.6.0]: https://github.com/IsCedar/Relay/compare/v0.5.0...v0.6.0
[0.5.0]: https://github.com/IsCedar/Relay/compare/v0.4.0...v0.5.0
[0.4.0]: https://github.com/IsCedar/Relay/compare/v0.3.0...v0.4.0
[0.3.0]: https://github.com/IsCedar/Relay/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/IsCedar/Relay/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/IsCedar/Relay/releases/tag/v0.1.0
