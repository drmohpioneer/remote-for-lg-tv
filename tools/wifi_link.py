#!/usr/bin/env python3
"""Let Xcode see a paired iPhone over Wi-Fi when the router blocks Bonjour discovery.

How it works:
1. Queries candidate LAN hosts (from ARP table or --ip) via unicast mDNS (UDP/5353)
   for `_remotepairing._tcp.local`.
2. Decodes the live PTR / SRV / TXT / A records returned directly by the iPhone.
3. Registers them locally using Apple's official `dns-sd -P` Bonjour proxy so
   `xcrun devicectl`, `xcodebuild`, and DeviceHub see the iPhone as `available (paired)`.

Usage:
  python3 wifi_link.py            # auto-discover on LAN & hold proxy open (Ctrl-C to stop)
  python3 wifi_link.py --ip 192.168.1.20
  python3 wifi_link.py --check    # verify discovery + devicectl once, then exit
"""

from __future__ import annotations

import argparse
import re
import signal
import socket
import struct
import subprocess
import sys
import time


def build_mdns_query(name: str, qtype: int = 12) -> bytes:
    header = struct.pack("!HHHHHH", 0, 0, 1, 0, 0, 0)
    labels = b"".join(bytes([len(p)]) + p.encode("utf-8") for p in name.split(".")) + b"\x00"
    # 0x8001 = IN class + unicast-response (QU) bit
    return header + labels + struct.pack("!HH", qtype, 0x8001)


def read_dns_name(data: bytes, offset: int) -> tuple[str, int]:
    labels: list[str] = []
    jumped = False
    orig_offset = offset
    seen: set[int] = set()
    while offset < len(data):
        if offset in seen:
            break
        seen.add(offset)
        length = data[offset]
        if length == 0:
            offset += 1
            break
        if (length & 0xC0) == 0xC0:
            ptr = ((length & 0x3F) << 8) | data[offset + 1]
            if not jumped:
                orig_offset = offset + 2
                jumped = True
            offset = ptr
        else:
            offset += 1
            labels.append(data[offset : offset + length].decode("utf-8", "replace"))
            offset += length
    return ".".join(labels), (orig_offset if jumped else offset)


def query_remotepairing(ip: str, timeout: float = 1.5) -> dict | None:
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.settimeout(timeout)
    try:
        sock.sendto(build_mdns_query("_remotepairing._tcp.local", 12), (ip, 5353))
        data, _ = sock.recvfrom(4096)
    except OSError:
        return None
    finally:
        sock.close()

    if len(data) < 12:
        return None
    _, _, qd, an, ns, ar = struct.unpack("!HHHHHH", data[:12])
    off = 12
    for _ in range(qd):
        _, off = read_dns_name(data, off)
        off += 4

    instance_full = None
    target_host = None
    port = None
    txts: list[str] = []
    ipv4 = ip

    for _ in range(an + ns + ar):
        if off + 10 > len(data):
            break
        name, off = read_dns_name(data, off)
        rtype, _, _, rdlen = struct.unpack("!HHIH", data[off : off + 10])
        off += 10
        rdata = data[off : off + rdlen]
        if rtype == 12 and name.lower().startswith("_remotepairing._tcp"):
            instance_full, _ = read_dns_name(data, off)
        elif rtype == 33 and len(rdata) >= 6:
            _, _, port = struct.unpack("!HHH", rdata[:6])
            target_host, _ = read_dns_name(data, off + 6)
        elif rtype == 16:
            p = 0
            while p < len(rdata):
                ln = rdata[p]
                p += 1
                txts.append(rdata[p : p + ln].decode("utf-8", "replace"))
                p += ln
        elif rtype == 1 and len(rdata) == 4:
            ipv4 = socket.inet_ntoa(rdata)
        off += rdlen

    if not instance_full or not target_host or not port:
        return None

    instance_name = instance_full.split("._remotepairing._tcp")[0]
    return {
        "instance": instance_name,
        "host": target_host,
        "port": port,
        "ip": ipv4,
        "txt": txts,
    }


def arp_candidates() -> list[str]:
    out = subprocess.run(["arp", "-a"], capture_output=True, text=True, check=False).stdout
    ips: list[str] = []
    for match in re.finditer(r"\((\d+\.\d+\.\d+\.\d+)\)", out):
        ip = match.group(1)
        if ip.endswith(".1") or ip.endswith(".255") or ip.startswith("224.") or ip.startswith("239."):
            continue
        if ip not in ips:
            ips.append(ip)
    return ips


def local_subnet_prefix() -> str | None:
    out = subprocess.run(["ipconfig", "getifaddr", "en0"], capture_output=True, text=True, check=False).stdout.strip()
    parts = out.split(".")
    if len(parts) == 4:
        return ".".join(parts[:3])
    return None


def discover_iphone(explicit_ip: str | None) -> dict | None:
    if explicit_ip:
        return query_remotepairing(explicit_ip, timeout=2.0)

    # 1. Fast pass over current ARP table
    for ip in arp_candidates():
        rec = query_remotepairing(ip, timeout=0.6)
        if rec:
            return rec

    # 2. Gentle sweep of common DHCP range (.2 .. .50) if ARP was cold
    prefix = local_subnet_prefix()
    if prefix:
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        sock.settimeout(1.2)
        payload = build_mdns_query("_remotepairing._tcp.local", 12)
        for last in range(2, 51):
            try:
                sock.sendto(payload, (f"{prefix}.{last}", 5353))
            except OSError:
                pass
        end = time.time() + 1.8
        while time.time() < end:
            try:
                _, addr = sock.recvfrom(4096)
                rec = query_remotepairing(addr[0], timeout=1.0)
                if rec:
                    sock.close()
                    return rec
            except OSError:
                break
        sock.close()
    return None


def announce_all() -> list:
    """Announce every iPhone that answers directly. The caller stops the returned processes."""
    first = discover_iphone(None)
    records = [first] if first else []
    records += [r for ip in arp_candidates() if (r := query_remotepairing(ip, timeout=0.6))]
    procs, seen = [], set()
    for rec in records:
        if rec["instance"] in seen:
            continue
        seen.add(rec["instance"])
        procs.append(subprocess.Popen(
            ["dns-sd", "-P", rec["instance"], "_remotepairing._tcp", "local", str(rec["port"]),
             rec["host"], rec["ip"], *rec["txt"]],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL))
    if procs:
        time.sleep(3)
    return procs


def main() -> int:
    parser = argparse.ArgumentParser(description="Proxy iPhone _remotepairing._tcp over unicast Wi-Fi.")
    parser.add_argument("--ip", help="Explicit iPhone IP address (skips LAN scan)")
    parser.add_argument("--check", action="store_true", help="Verify devicectl sees the iPhone, then exit")
    args = parser.parse_args()

    rec = discover_iphone(args.ip)
    if not rec:
        print("ERROR: No iPhone answered unicast mDNS (_remotepairing._tcp) on UDP/5353.", file=sys.stderr)
        print("Make sure iPhone is unlocked on the same Wi-Fi (VPN off), or pass --ip <iPhone-IP>.", file=sys.stderr)
        return 1

    print(
        f"Found {rec['host']} at {rec['ip']}:{rec['port']} "
        f"(instance={rec['instance']}, txt={' '.join(rec['txt'])})"
    )

    cmd = [
        "dns-sd",
        "-P",
        rec["instance"],
        "_remotepairing._tcp",
        "local",
        str(rec["port"]),
        rec["host"],
        rec["ip"],
        *rec["txt"],
    ]
    proc = subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    def cleanup(_sig=None, _frame=None):
        if proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(timeout=2)
            except subprocess.TimeoutExpired:
                proc.kill()

    signal.signal(signal.SIGINT, cleanup)
    signal.signal(signal.SIGTERM, cleanup)

    try:
        time.sleep(2.0)
        res = subprocess.run(["xcrun", "devicectl", "list", "devices"], capture_output=True, text=True, check=False)
        for line in res.stdout.splitlines():
            if "Name" in line or "physical" in line or "iPhone" in line:
                print(line)
        if args.check:
            return 0 if "available (paired)" in res.stdout or "connected" in res.stdout else 2
        print("Proxy active. Keep this running while deploying/debugging over Wi-Fi (Ctrl-C to stop).")
        proc.wait()
        return 0
    finally:
        cleanup()


if __name__ == "__main__":
    raise SystemExit(main())
