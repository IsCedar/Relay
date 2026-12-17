English | [简体中文](README.zh-CN.md)

# Relay

Relay is a native macOS app for viewing and controlling an Android phone from the Mac. It mirrors the phone screen into a window over USB or Wi-Fi using [scrcpy](https://github.com/Genymobile/scrcpy)'s server, forwards the Mac keyboard, mouse and trackpad to the phone, and moves files between the two.

The interface is in English and Simplified Chinese. Relay uses Simplified Chinese when the Mac prefers it and English otherwise.

## Features

- Pairs over USB and remembers the authorized phone; wireless connections are paired with a pairing code or connected manually, and found again over mDNS.
- Mirrors the phone in one window at the phone's aspect ratio. Best Size matches the phone's physical size, and the window can stay on top.
- Turns the phone's own display off while the Mac is in control, without locking the phone.
- Clicks, drags, two-finger swipes and pinches become taps, swipes and zooms on the phone, and the keyboard and pasted text are sent to the phone.
- Sends files, folders, and photos and videos dragged from Photos to the phone by dropping them on the mirror, and moves files the phone puts in a set folder to the Mac.
- Plays the phone's audio on the Mac and can sync text copied on the phone to the Mac clipboard.
- Pauses when the Mac locks, sleeps or switches users, and resumes afterwards.

## Requirements

- macOS 14 or later.
- `adb` from Android SDK Platform-Tools.
- An Android phone with USB debugging enabled in Developer options. Audio forwarding needs Android 11 or later.
- `scrcpy-server` 4.0. Relay offers to download it on first use and checks its SHA-256.

## Installation

1. Download `Relay.dmg` from [Releases](https://github.com/IsCedar/Relay/releases), open it, and drag Relay to Applications.
2. Relay is not notarized, so macOS blocks the first launch. Open System Settings > Privacy & Security and click Open Anyway for Relay.

## Usage

1. Connect the phone over USB, unlock it, and accept the debugging prompt on the phone. On Xiaomi phones, also enable USB debugging (Security settings).
2. For Wi-Fi, put the phone and the Mac on the same network, enable Wireless debugging on the phone, and connect from Manage Connection in Relay. Allow local network access if macOS asks.
3. Unlock the phone, then start mirroring. Relay turns the phone's display off and the phone stays unlocked.

While mirroring:

| Action | Result |
| --- | --- |
| Click / hold | Tap / touch and hold |
| Two-finger swipe | One-finger swipe in the same direction |
| Pinch | Zoom |
| Right-click, `Esc` or `⌘3` | Back |
| `⌘1` / `⌘2` | Home / Recents |
| `⌘C` | Copy the phone's selected text to the Mac |
| `⌘V` | Paste Mac text into the phone |
| Press a volume key twice on the phone | Hand control back to the phone |
| Use Touch ID or Mac Password on the paused window | Take control back on the Mac |
| Power key on the phone | Locks the phone and ends the session |

Rest the pointer above the screen to show the title bar, with Recents, Home and a menu for Best Size, Back and Keep on Top.

### Files

- **Mac to phone:** drop files or folders on the mirror. They go to `Download/Relay` on the phone, one at a time, with a banner that shows progress and can cancel. A name already on the phone is numbered rather than overwritten.
- **Phone to Mac:** put files in `Download/Relay/Send to Mac` on the phone. While mirroring, they move to `~/Downloads/Relay` on the Mac and are deleted from the phone, or kept in its `Sent to Mac` subfolder if Settings say so.

### Settings

Settings are in the Relay menu > Settings… (`⌘,`):

- **General:** the phone and its connection, connecting on launch, and the interface language.
- **Mirror:** video quality and frame rate, audio, clipboard sync, and Keep on Top.
- **Controls:** whether a right click goes back or touches and holds.
- **Files:** the Mac folder for files from the phone, and whether those files are deleted from the phone or kept.

## Known limitations

- The phone must be unlocked on the phone itself before mirroring starts. If it locks or sleeps during a session, the session ends.
- The phone's touchscreen does not respond while its display is off; use the volume keys to hand control back.
- After the volume-key handoff, media and ring volume return to their values from the start of the session, which also undoes any single volume change made on the phone during the session.
- Typing Chinese and `⌘V` replace the phone's clipboard.
- Files in `Send to Mac` move only while mirroring. Folders put there are skipped.
- Video quality, frame rate, audio and clipboard sync take effect the next time mirroring starts, and a language change after Relay is reopened.

## License

Relay is released under the [MIT License](LICENSE).
