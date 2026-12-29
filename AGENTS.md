# Installing TV Remote for a person

You are helping someone put this app on their iPhone. They may not be technical. Do the work yourself, and hand over only the steps marked **their turn**. Explain each of those in one or two plain sentences and wait until they say it is done.

## Rules

- Never ask for, type or store an Apple ID password or a verification code. The person enters them in Xcode or Sideloadly.
- Do not change the app's code to make an install work.
- Do not delete apps, certificates or profiles without asking.
- If the same step fails twice, stop, show the exact message and explain it.

## 1. Which computer?

- **Mac:** continue below.
- **Windows:** follow [docs/WINDOWS.md](docs/WINDOWS.md). Xcode does not exist on Windows, so do not try to build the app there.
- **Linux:** no tested way. Say so.

The phone must be an iPhone with iOS 17 or later. There is no Android version.

## 2. Mac

Clone into the home folder, for example `~/remote-for-lg-tv`. Not Desktop, Documents or Downloads: macOS blocks the renewal job from reading them.

```bash
python3 tools/install.py --check
```

It changes nothing and lists what is missing. Fix each `[missing]` line:

| Missing | Who | What |
|---|---|---|
| Xcode | their turn | Install Xcode from the Mac App Store. It is free and large, so check free disk space first. Open it once and accept the iOS platform. |
| Xcode not selected | their turn | They run the `sudo` command that is printed. |
| Apple account | their turn | Xcode > Settings > Accounts > +, sign in. A free account is enough. |
| iPhone | their turn | Connect by cable, unlock, tap Trust. |
| Developer Mode | their turn | iPhone Settings > Privacy & Security > Developer Mode, on, restart, confirm. The switch appears only after the phone has been connected to Xcode. |

Before a repeat install, explain that the installer can replace this app’s expiring signing profile for the selected phone. Ask for consent to that replacement before proceeding. Then run the installer.

```bash
python3 tools/install.py
```

Exit code 2 means a person has to act, and the text after `YOUR TURN` says how. After the first install they must trust the app: iPhone Settings > General > VPN & Device Management > their Apple ID > Trust.

## 3. First start

Their turn: TV on, phone on the same Wi-Fi, open **TV Remote**, allow **Local Network**, type the code that appears on the TV.

Ask them to move the pointer and change the volume. The install is finished only when the TV reacts.

## 4. Renewal (Mac)

A free Apple account signs an app for 7 days. Explain that automatic renewal replaces this app’s expiring signing profile and reinstalls the app. Ask if they want that recurring action. If they agree, run these commands.

```bash
python3 tools/install.py --auto-renew
python3 tools/install.py --status
```

This adds one background job that checks every 2 hours. `--stop-renew` removes it.

## If something is wrong

| Problem | Try |
|---|---|
| No TV found | TV on? Same Wi-Fi, not a guest network? iPhone Settings > Privacy & Security > Local Network > TV Remote on? VPN off? |
| Still not found | Help them find the TV's IP address yourself: look for the TV in this computer's local network (`arp -a`, then check which device has port 3000 or 3001 open). Then their turn: tap the TV name at the top of the app, type it in TV Address (IP), tap Save & Connect. |
| No code on the TV | Tap Get a new code, or use the option to accept on the TV. |
| Pointer stutters | Put the TV on 2.4 GHz Wi-Fi. |
| TV does not switch on | Turn on "Turn on via Wi-Fi" in the TV settings, then connect once while the TV is on. |
| App opens and closes at once | The 7 days ended. Install again. |

When it works, invite them to report their TV model with the "My TV report" issue form, so the next person knows.
