English | [简体中文](README.zh-CN.md)

# Relay

Relay is a native macOS app for viewing and controlling an Android phone from the Mac. It mirrors the phone screen into a window over USB or Wi-Fi using [scrcpy](https://github.com/Genymobile/scrcpy)'s server, and forwards the Mac keyboard, mouse and trackpad to the phone.

The app interface is in Chinese.

## Features

- Pairs over USB and remembers the authorized phone; wireless connections are paired with a pairing code or connected manually, and found again over mDNS.
- Mirrors the phone in a window sized to its display, with the placement remembered per phone.
- Turns the phone's own display off while the Mac is in control, without locking the phone.
- Clicks and drags become taps and swipes, two-finger trackpad scrolling becomes a one-finger swipe, and the keyboard and pasted text are sent to the phone.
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
2. For Wi-Fi, put the phone and the Mac on the same network, enable Wireless debugging on the phone, and connect from 管理连接 in Relay. Allow local network access if macOS asks.
3. Unlock the phone, then start mirroring. Relay turns the phone's display off and the phone stays unlocked.

While mirroring:

| Action | Result |
| --- | --- |
| `⌘1` / `⌘2` / `⌘3` | Home / Recents / Back |
| `⌘C` | Copy the phone's selected text to the Mac |
| `⌘V` | Paste Mac text into the phone |
| Press a volume key twice on the phone | Hand control back to the phone |
| 切回手机 (phone button) in the Relay toolbar | Hand control back to the phone |
| 继续镜像 on the paused window | Take control back after the Mac password or Touch ID |
| Power key on the phone | Locks the phone and ends the session |

Settings are in the Relay menu > 设置… (`⌘,`): automatic connection on launch, audio, clipboard sync, and trackpad scroll direction.

## Known limitations

- The phone must be unlocked on the phone itself before mirroring starts. If it locks or sleeps during a session, the session ends.
- The phone's touchscreen does not respond while its display is off; use the volume keys to hand control back.
- After the volume-key handoff, media and ring volume return to their values from the start of the session, which also undoes any single volume change made on the phone during the session.
- Typing Chinese and `⌘V` replace the phone's clipboard.
