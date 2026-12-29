# Install on a Mac by hand

You need Xcode (free, from the Mac App Store), an iPhone with iOS 17 or later, a cable for the first time, and a free Apple account.

1. Open Xcode once. In **Settings > Accounts** press **+** and sign in with your Apple ID.
2. Connect the iPhone, unlock it and tap **Trust**.
3. On the iPhone open **Settings > Privacy & Security > Developer Mode**, switch it on and restart.
4. In Terminal:

   ```bash
   cd ~
   git clone https://github.com/drmohpioneer/remote-for-lg-tv
   cd remote-for-lg-tv
   python3 tools/install.py
   ```

5. On the iPhone open **Settings > General > VPN & Device Management**, tap your Apple ID and tap **Trust**.
6. Open **TV Remote**, allow Local Network and type the code from the TV.

## Keep it working

A free Apple account signs an app for 7 days. When you reinstall, the installer may replace the expiring signing profile for this app and phone. To let your Mac do this automatically over Wi-Fi, run the following command.

```bash
python3 tools/install.py --auto-renew
```

`--status` shows the days left. `--stop-renew` switches it off.

## Remove it

Run `python3 tools/install.py --stop-renew`, delete the app from the iPhone, then delete this folder and `~/Library/Application Support/tv-remote-installer`.
