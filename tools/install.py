#!/usr/bin/env python3
"""Build TV Remote and put it on your iPhone. Works with a free Apple account.

    python3 tools/install.py --check       what is ready and what is missing (changes nothing)
    python3 tools/install.py               build and install on the connected iPhone
    python3 tools/install.py --auto-renew  reinstall by itself before Apple's 7 days end
    python3 tools/install.py --stop-renew  switch the automatic renewal off
    python3 tools/install.py --status      days left on each iPhone

Options: --device <id> picks one iPhone, --team <id> picks one Apple team.
Exit codes: 0 done, 1 failed, 2 a person has to do something first (the text says what).
"""

from __future__ import annotations

import argparse
import datetime as dt
import fcntl
import json
import os
import plistlib
import re
import secrets
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LOCAL = ROOT / "Config/Local.xcconfig"
HOME = Path.home()
STATE_DIR = HOME / "Library/Application Support/tv-remote-installer"
STATE = STATE_DIR / "state.json"
BUILD = STATE_DIR / "build"
APP = BUILD / "Build/Products/Release-iphoneos/LGRemote.app"
PROFILES = HOME / "Library/Developer/Xcode/UserData/Provisioning Profiles"
LABEL = "io.github.tvremote.renew"
PLIST = HOME / f"Library/LaunchAgents/{LABEL}.plist"

RENEW_AT = dt.timedelta(days=4)
WARN_AT = dt.timedelta(hours=36)


class NeedsPerson(Exception):
    """Something only the owner of the phone or the Apple account can do."""


def say(text: str) -> None:
    print(text, flush=True)


def run(cmd: list, timeout: int = 60) -> subprocess.CompletedProcess:
    try:
        return subprocess.run([str(c) for c in cmd], capture_output=True, text=True, timeout=timeout, check=False)
    except FileNotFoundError:
        return subprocess.CompletedProcess(cmd, 127, "", f"{cmd[0]} not found")
    except subprocess.TimeoutExpired:
        return subprocess.CompletedProcess(cmd, 124, "", f"timed out after {timeout} s")


def now() -> dt.datetime:
    return dt.datetime.now(dt.timezone.utc)


# ---------- what is on this Mac ----------

def check_xcode() -> str:
    res = run(["xcodebuild", "-version"])
    if res.returncode == 0:
        return res.stdout.splitlines()[0]
    if Path("/Applications/Xcode.app").exists():
        raise NeedsPerson("Xcode is installed but not selected or not opened yet. Open Xcode once, accept its "
                          "licence, then run:\n  sudo xcode-select -s /Applications/Xcode.app")
    raise NeedsPerson("Xcode is missing. Install it from the Mac App Store (free, a large download), open it once "
                      "and let it add the iOS platform.")


def signed_in_teams() -> list:
    raw = subprocess.run(["defaults", "export", "com.apple.dt.Xcode", "-"], capture_output=True, check=False).stdout
    try:
        prefs = plistlib.loads(raw)
    except Exception:
        return []
    teams = {}
    for key in ("IDEProvisioningTeamByIdentifier", "IDEProvisioningTeams"):
        for group in (prefs.get(key) or {}).values():
            for team in group if isinstance(group, list) else []:
                if team.get("teamID"):
                    teams[team["teamID"]] = {"id": team["teamID"], "name": team.get("teamName", ""),
                                             "free": bool(team.get("isFreeProvisioningTeam"))}
    return list(teams.values())


def pick_team(wanted: str | None) -> str:
    saved = read_local().get("APP_TEAM_ID")
    if wanted or saved:
        return wanted or saved
    teams = signed_in_teams()
    if not teams:
        raise NeedsPerson("No Apple account in Xcode. Open Xcode > Settings > Accounts, press + and sign in with "
                          "your Apple ID. A free account is enough. Never give the password to an AI.")
    if len(teams) > 1:
        listed = "\n".join(f"  --team {t['id']}   {t['name']}{' (free)' if t['free'] else ''}" for t in teams)
        raise NeedsPerson(f"More than one Apple team is signed in. Choose one:\n{listed}")
    return teams[0]["id"]


def iphones() -> list:
    with tempfile.TemporaryDirectory() as tmp:
        out = Path(tmp) / "devices.json"
        run(["xcrun", "devicectl", "list", "devices", "--json-output", out], timeout=60)
        try:
            found = json.loads(out.read_text())["result"]["devices"]
        except Exception:
            return []
    phones = []
    for d in found:
        hw, link, props = d["hardwareProperties"], d["connectionProperties"], d["deviceProperties"]
        if hw.get("reality") == "virtual" or link.get("transportType") == "sameMachine" or hw.get("deviceType") != "iPhone":
            continue
        phones.append({"id": hw["udid"], "name": props.get("name", "iPhone"), "ios": props.get("osVersionNumber", "?"),
                       "paired": link.get("pairingState") == "paired",
                       "reachable": link.get("tunnelState") in ("connected", "disconnected"),
                       "developer_mode": props.get("developerModeStatus") != "disabled"})
    return phones


def pick_phone(wanted: str | None) -> dict:
    phones = [p for p in iphones() if not wanted or p["id"] == wanted]
    ready = [p for p in phones if p["reachable"]]
    if not ready:
        raise NeedsPerson("No iPhone is reachable. Connect it with a cable, unlock it and tap Trust This Computer.")
    if len(ready) > 1:
        listed = "\n".join(f"  --device {p['id']}   {p['name']}" for p in ready)
        raise NeedsPerson(f"More than one iPhone is reachable. Choose one:\n{listed}")
    phone = ready[0]
    if not phone["paired"]:
        raise NeedsPerson("Unlock the iPhone and tap Trust This Computer.")
    if not phone["developer_mode"]:
        raise NeedsPerson("Developer Mode is off on the iPhone. Settings > Privacy & Security > Developer Mode, "
                          "switch it on, restart the phone and confirm.")
    return phone


# ---------- this person's own signing values ----------

def read_local() -> dict:
    if not LOCAL.exists():
        return {}
    return dict(re.findall(r"^\s*(\w+)\s*=\s*(\S+)\s*$", LOCAL.read_text(), re.M))


def write_local(team: str) -> str:
    # Apple refuses an app ID that another account already uses, so every copy gets its own.
    bundle = read_local().get("APP_BUNDLE_ID") or f"io.github.tvremote.u{secrets.token_hex(4)}"
    LOCAL.write_text(f"// Written by tools/install.py. Private to this Mac, ignored by git.\n"
                     f"APP_BUNDLE_ID = {bundle}\nAPP_TEAM_ID = {team}\n")
    return bundle


# ---------- signing profiles: Apple gives a free account 7 days ----------

def read_profile(path: Path) -> dict | None:
    out = subprocess.run(["security", "cms", "-D", "-i", str(path)], capture_output=True, check=False).stdout
    try:
        return plistlib.loads(out)
    except Exception:
        return None


def expiry(profile: dict) -> dt.datetime:
    return profile["ExpirationDate"].replace(tzinfo=dt.timezone.utc)


def set_aside(bundle: str, udid: str) -> list:
    """Xcode reuses a saved profile until it dies. Out of its sight, Apple issues a new one."""
    moved = []
    for path in PROFILES.glob("*.mobileprovision"):
        prof = read_profile(path)
        app_id = (prof or {}).get("Entitlements", {}).get("application-identifier", "")
        if prof and app_id.endswith(f".{bundle}") and udid in prof.get("ProvisionedDevices", []) \
                and expiry(prof) - now() < dt.timedelta(days=6):
            keep = STATE_DIR / f"previous-{path.name}"
            shutil.move(str(path), keep)
            moved.append((path, keep))
    return moved


def explain_build_failure(text: str) -> Exception:
    known = [
        ("No Account for Team", "Xcode is signed out of this Apple account. Xcode > Settings > Accounts, sign in again."),
        ("No Accounts", "No Apple account in Xcode. Xcode > Settings > Accounts, sign in."),
        ("PLA Update available", "Apple has a new agreement to accept. Sign in at developer.apple.com/account and accept it."),
        ("maximum App ID limit", "A free Apple account can make 10 app IDs in 7 days and this one is full. Wait, or use another account."),
        ("is not installed. Please download", "The iOS platform is missing in Xcode. Run: xcodebuild -downloadPlatform iOS"),
        ("errSecInternalComponent", "The Mac's keychain is locked. Unlock the Mac and allow codesign when it asks."),
    ]
    for needle, advice in known:
        if needle in text:
            return NeedsPerson(advice)
    errors = [ln.strip() for ln in text.splitlines() if "error:" in ln]
    return RuntimeError("Build failed:\n  " + "\n  ".join(errors[:5] or text.splitlines()[-5:]))


def build(bundle: str, udid: str) -> dt.datetime:
    moved = set_aside(bundle, udid)
    try:
        res = run(["xcodebuild", "-project", ROOT / "LGRemote.xcodeproj", "-scheme", "LGRemote",
                   "-configuration", "Release", "-destination", f"platform=iOS,id={udid}",
                   "-derivedDataPath", BUILD, "-allowProvisioningUpdates", "build"], timeout=1200)
        if res.returncode != 0:
            raise explain_build_failure(res.stdout + res.stderr)
        prof = read_profile(APP / "embedded.mobileprovision")
        if not prof or udid not in prof.get("ProvisionedDevices", []):
            raise RuntimeError("Xcode signed the app for another iPhone.")
    except BaseException:
        for original, keep in moved:
            if keep.exists() and not original.exists():
                shutil.move(str(keep), original)
        raise
    for _, keep in moved:
        keep.unlink(missing_ok=True)
    return expiry(prof)


def install(udid: str) -> None:
    res = run(["xcrun", "devicectl", "device", "install", "app", "--device", udid, APP], timeout=300)
    if res.returncode == 0:
        return
    text = res.stdout + res.stderr
    if "maximum number" in text.lower():
        raise NeedsPerson("A free Apple account allows 3 self-installed apps per iPhone. Delete one, then run this again.")
    if "locked" in text.lower():
        raise NeedsPerson("Unlock the iPhone and run this again.")
    errors = [ln.strip() for ln in text.splitlines() if "error" in ln.lower()]
    raise RuntimeError("Install failed: " + " | ".join(errors[:2] or ["no reason given"]))


# ---------- saved state ----------

def load_state() -> dict:
    return json.loads(STATE.read_text()) if STATE.exists() else {"phones": {}}


def save_state(state: dict) -> None:
    tmp = STATE.with_suffix(".tmp")
    tmp.write_text(json.dumps(state, indent=2))
    tmp.replace(STATE)


def time_left(phone: dict) -> dt.timedelta:
    return dt.datetime.fromisoformat(phone["expires"]) - now()


# ---------- commands ----------

def cmd_check(args) -> int:
    ok = True
    for title, step in (("Xcode", check_xcode), ("Apple account", lambda: "team " + pick_team(args.team)),
                        ("iPhone", lambda: "{name}, iOS {ios}".format(**pick_phone(args.device)))):
        try:
            say(f"[ready]   {title}: {step()}")
        except NeedsPerson as need:
            ok = False
            say(f"[missing] {title}: {need}")
    return 0 if ok else 2


def cmd_install(args) -> int:
    say(f"Using {check_xcode()}")
    team, phone = pick_team(args.team), pick_phone(args.device)
    bundle = write_local(team)
    say(f"Building for {phone['name']}. The first build takes a few minutes...")
    expires = build(bundle, phone["id"])
    install(phone["id"])
    state = load_state()
    state["phones"][phone["id"]] = {"name": phone["name"], "expires": expires.isoformat()}
    save_state(state)
    say(f"Installed on {phone['name']}. It works until {expires.astimezone():%A %d %B, %H:%M}.")
    launched = run(["xcrun", "devicectl", "device", "process", "launch", "--device", phone["id"], bundle])
    if launched.returncode != 0:
        say("First time on this iPhone? Settings > General > VPN & Device Management > your Apple ID > Trust. "
            "Then open TV Remote.")
    return 0


def notify(text: str) -> None:
    run(["osascript", "-e", "on run argv", "-e", 'display notification (item 1 of argv) with title "TV Remote"',
         "-e", "end run", text])


def cmd_renew(args) -> int:
    state = load_state()
    due = {u: p for u, p in state["phones"].items() if args.force or time_left(p) <= RENEW_AT}
    if not due:
        return 0
    links = []
    failed = False
    try:
        if not set(due) <= {p["id"] for p in iphones() if p["reachable"]}:
            sys.path.insert(0, str(ROOT / "tools"))
            import wifi_link
            links = wifi_link.announce_all()
        for udid, phone in due.items():
            try:
                pick_phone(udid)
                expires = build(write_local(pick_team(None)), udid)
                install(udid)
                phone["expires"] = expires.isoformat()
                save_state(state)
                say(f"{now():%F %T}Z renewed {phone['name']} until {expires:%F %T}Z")
            except Exception as exc:
                failed = True
                say(f"{now():%F %T}Z {phone['name']}: {exc}")
                if time_left(phone) <= WARN_AT:
                    notify(f"The remote on {phone['name']} stops soon. Unlock the iPhone on the same Wi-Fi as this Mac.")
    finally:
        for proc in links:
            proc.terminate()
    return 1 if failed else 0


def cmd_auto_renew(_args) -> int:
    if not load_state()["phones"]:
        raise NeedsPerson("Install the app first: python3 tools/install.py")
    for name in ("Desktop", "Documents", "Downloads"):
        if (HOME / name) in ROOT.parents:
            raise NeedsPerson(f"macOS blocks background jobs from reading the {name} folder. Move this project to your "
                              f"home folder (for example ~/{ROOT.name}) and run this again from there.")
    log = STATE_DIR / "renew.log"
    PLIST.parent.mkdir(parents=True, exist_ok=True)
    PLIST.write_bytes(plistlib.dumps({
        "Label": LABEL, "ProgramArguments": ["/usr/bin/python3", str(ROOT / "tools/install.py"), "--renew"],
        "StartInterval": 7200, "RunAtLoad": True, "StandardOutPath": str(log), "StandardErrorPath": str(log),
        "EnvironmentVariables": {"PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "PYTHONDONTWRITEBYTECODE": "1"}}))
    domain = f"gui/{os.getuid()}"
    run(["launchctl", "bootout", f"{domain}/{LABEL}"])
    time.sleep(1)
    res = run(["launchctl", "bootstrap", domain, PLIST])
    if res.returncode != 0:
        raise RuntimeError("macOS refused the background job: " + res.stderr.strip())
    say("Automatic renewal is on. The Mac checks every 2 hours and reinstalls when 4 days or less are left.\n"
        "The iPhone needs to be on the same Wi-Fi as the Mac now and then.")
    return 0


def cmd_stop_renew(_args) -> int:
    run(["launchctl", "bootout", f"gui/{os.getuid()}/{LABEL}"])
    PLIST.unlink(missing_ok=True)
    say("Automatic renewal is off.")
    return 0


def cmd_status(_args) -> int:
    phones = load_state()["phones"]
    for phone in phones.values():
        say(f"{phone['name']}: {max(0.0, time_left(phone).total_seconds() / 86400):.1f} days left")
    if not phones:
        say("Not installed from this Mac yet.")
    say("Automatic renewal: " + ("on" if PLIST.exists() else "off"))
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    mode = parser.add_mutually_exclusive_group()
    for flag in ("--check", "--auto-renew", "--stop-renew", "--status", "--renew"):
        mode.add_argument(flag, action="store_true", help=argparse.SUPPRESS)
    parser.add_argument("--force", action="store_true", help=argparse.SUPPRESS)
    parser.add_argument("--device", help=argparse.SUPPRESS)
    parser.add_argument("--team", help=argparse.SUPPRESS)
    args = parser.parse_args()
    if sys.platform != "darwin":
        say("This tool needs a Mac. On Windows follow docs/WINDOWS.md.")
        return 2
    command = (cmd_check if args.check else cmd_auto_renew if args.auto_renew else cmd_stop_renew if args.stop_renew
               else cmd_status if args.status else cmd_renew if args.renew else cmd_install)
    if command in (cmd_check, cmd_status):
        return command(args)
    STATE_DIR.mkdir(parents=True, exist_ok=True)
    with open(STATE_DIR / "lock", "w") as lock:
        if command in (cmd_install, cmd_renew):
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                say("Another install is already running.")
                return 1
        try:
            return command(args)
        except NeedsPerson as need:
            say(f"YOUR TURN: {need}")
            return 2
        except RuntimeError as exc:
            say(str(exc))
            return 1


if __name__ == "__main__":
    sys.exit(main())
