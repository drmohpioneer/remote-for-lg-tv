# Install from Windows

**We haven’t tested this Windows installation yet.** Please open an issue and tell us whether it worked, which step you reached and any error message. Leave out account and device identifiers.

Windows cannot build iPhone apps, so you use the ready-made file and a free program called [Sideloadly](https://sideloadly.io). Sideloadly is made by someone else, not by this project. It signs the app with your own Apple account.

You need an iPhone with iOS 17 or later, a cable and a free Apple account. If you do not want to type your main Apple ID into a third-party program, create a separate free Apple account for this. Sideloadly says it sends your login only to Apple.

1. Install **iTunes** and **iCloud** from Apple's website, using the links on [sideloadly.io](https://sideloadly.io). The Microsoft Store versions do not work with it. Remove those first.
2. Install **Sideloadly**.
3. On the project page, open **Releases**, select the latest release and download `TVRemote.ipa` under **Assets**.
4. Connect the iPhone, unlock it and tap **Trust**.
5. Open Sideloadly, drag `TVRemote.ipa` into it, enter your Apple ID and press **Start**.
6. On the iPhone open **Settings > General > VPN & Device Management**, tap your Apple ID and tap **Trust**.
7. Open **Settings > Privacy & Security > Developer Mode**, switch it on and restart.
8. Open **TV Remote**, allow Local Network and type the code from the TV.

## Keep it working

A free Apple account signs an app for 7 days. Sideloadly can sign it again by itself while the PC is on and the iPhone is on the same Wi-Fi or connected by cable. Its [help page](https://sideloadly.io/faq) explains how to switch that on. Without it, repeat step 5 each week with the same Apple ID.

A free account allows 3 self-installed apps on an iPhone at once.
