# Remote for LG TV

Turn your iPhone into a full remote for an LG smart TV: touchpad, wrist pointer and live typing in Arabic and English. It talks to the TV directly over your home Wi-Fi. No account, no ads, no server.

<p align="center">
  <img src="docs/screenshots/pointer.png" width="23%" alt="Touchpad with a separate scroll strip">
  <img src="docs/screenshots/classic.png" width="23%" alt="Classic remote with arrows and playback controls">
  <img src="docs/screenshots/keyboard.png" width="23%" alt="Searching YouTube in Arabic for: how to fix the TV remote">
  <img src="docs/screenshots/numbers.png" width="23%" alt="Channel number pad">
</p>

## Why it exists

The remote of our LG TV died. A new one would have been easier, but I built this with AI in a day instead. The part I use most is the typing: searching YouTube in Arabic with arrow keys takes ages, and here the words appear on the TV as you type.

## What it does

- **Touchpad.** Slide a finger to move the TV pointer, tap to click, scroll on the side strip.
- **Air Mouse.** Tilt your wrist and the pointer follows.
- **Live typing.** Your words appear in YouTube search and in the TV's own text boxes as you type. English and Arabic are tested. You can paste a YouTube link too.
- **Classic remote.** Arrows, OK, Back, Home, volume, channels, numbers and playback.
- **Apps and inputs.** The list comes from your own TV.
- **Power.** Switches the TV off, and on again if the TV allows it over Wi-Fi.
- **Finds nearby TVs** on the same Wi-Fi. If your TV reports a stable identity, the app can find it again after its address changes.

## Install it with your AI

Open a coding agent that can run commands on your computer (Claude Code, Codex, or similar) and paste this:

```text
Install this iPhone app for me: https://github.com/drmohpioneer/remote-for-lg-tv
Read AGENTS.md in the repo and follow it step by step. Tell me clearly when it is my turn.
```

| Your computer | How it works | Time limit |
|---|---|---|
| Mac | The agent builds the app with Xcode and puts it on your iPhone | Optional automatic renewal |
| Windows | Your agent guides you through installing the ready-made file with Sideloadly. We haven’t tested this on Windows yet. Please report your result in Issues. | Sideloadly can renew it |

You need an iPhone with iOS 17 or later and a free Apple account. Apple lets a free account run its own apps for 7 days at a time, which is why there is a renewal.

Prefer to do it by hand? [Mac guide](docs/MAC.md) · [Windows guide](docs/WINDOWS.md)

## First start

1. Turn the TV on. Put the phone on the same Wi-Fi.
2. Open TV Remote and allow **Local Network**. Without it the phone cannot see the TV.
3. The app finds your TV by itself. If you have more than one, tap **Choose** and pick yours.
4. Type the code shown on the TV. You normally do this once.

**The app did not find your TV?** Tap **Retry** first. If it still finds nothing, you can type the TV's address yourself. It is a number like `192.168.1.50`, and there are two places to find it:

- **On the TV:** Settings > All Settings, then find **Wi-Fi Connection** (under Connection on older TVs, under System > Network on newer ones). Open your network and its **Advanced Wi-Fi Settings**, and look for **IP Address**. No remote? A USB mouse plugged into the TV may work.
- **In your router's page or app:** the list of connected devices, next to the name of the TV.

Then tap the TV name at the top of the app, type the number in **TV Address (IP)** and tap **Save & Connect**.

To switch the TV on from the phone, look in the TV settings for **Turn on via Wi-Fi** (the name and place differ between models).

## Tested on

I used my Mac to install the public release (v1.0.0) on my iPhone. It worked well on the one TV model I’ve tested so far.

| TV | webOS | iPhone | Result |
|---|---|---|---|
| LG 43UM7340PVA | 4.1 | iPhone 16, iOS 27 | Works |

Tried it on another model? [Share your TV report](https://github.com/drmohpioneer/remote-for-lg-tv/issues/new?template=tv-report.yml).

## How it got good

The first version looked finished. The real TV disagreed, one round at a time.

| What happened | What it really was | What changed |
|---|---|---|
| YouTube search, Apps and Settings did nothing, while every test passed | Two permission lists were swapped in the pairing message, so the TV refused | Fixed the order, and a test now guards it |
| The pointer kept freezing | The TV's 5 GHz Wi-Fi, not the app. It froze with the app closed too | Moved the TV to 2.4 GHz |
| The finger felt right, the wrist did not | Tilt, small hand shakes and uneven timing | Several rounds of tuning by hand on the real TV |
| Changing networks cut the TV off, with no remote to bring it back | It needed the Wi-Fi password typed on the TV itself | A USB keyboard and mouse. The Windows key opened Home |

That last one is worth remembering even if you never install this app.

## If the pointer stutters

On our TV the pointer froze about twice a second. The app was sending movements on time, so we measured the connection itself: 20 long gaps in 10 seconds on 5 GHz Wi-Fi, and none in 60 seconds on a 2.4 GHz network. If yours stutters, try the TV on 2.4 GHz.

## Privacy

Discovery checks devices on your local network. Use a trusted Wi-Fi network. The app has no analytics or developer server. It saves the pairing key and up to five recent YouTube searches on your phone. Searches go to YouTube through the TV.

## For developers

SwiftUI, no third-party packages.

```bash
xcodebuild test -project LGRemote.xcodeproj -scheme LGRemote -destination 'platform=iOS Simulator,name=iPhone 16'
```

| Folder | What is there |
|---|---|
| `LGRemote/Sources/Networking` | Finding the TV, pairing, commands, the fast pointer connection |
| `LGRemote/Sources/Motion` | Wrist movement to pointer movement |
| `LGRemote/Sources/UI` | Screens |
| `tools` | Installer, renewal, and the file for Windows |

Contributions are welcome: new TV models, languages, Android. See [CONTRIBUTING.md](CONTRIBUTING.md).

## Not made by LG

This is an independent project. It is not affiliated with, endorsed by or supported by LG Electronics. LG and webOS are trademarks of their owners.

[MIT licence](LICENSE)
