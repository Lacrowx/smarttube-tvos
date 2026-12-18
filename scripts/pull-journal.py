#!/usr/bin/env python3
"""Copies the app's response journal (SmartTubeCore/Diagnostics) to ~/DevTemp/smarttube/journal,
unpacks the kept answers there and lists the entries. The answers show what was watched: keep them
out of the repository.

Usage: scripts/pull-journal.py tv|sim <simulator name>
"""
import json
import os
import shutil
import subprocess
import sys
import zlib
from pathlib import Path

BUNDLE = "com.lacrowx.smarttube"
JOURNAL = "Library/Caches/ResponseJournal"
TARGET = Path.home() / "DevTemp/smarttube/journal"


def run(*command):
    return subprocess.run(command, check=True, capture_output=True, text=True).stdout


def apple_tv():
    """SMARTTUBE_TV, or the only paired Apple TV."""
    if device := os.environ.get("SMARTTUBE_TV"):
        return device
    listing = TARGET.parent / "devices.json"
    run("xcrun", "devicectl", "list", "devices", "--json-output", str(listing))
    devices = json.loads(listing.read_text())["result"]["devices"]
    listing.unlink()
    found = [
        d["hardwareProperties"]["udid"]
        for d in devices
        if d["hardwareProperties"].get("platform") == "tvOS" and d["hardwareProperties"].get("reality") == "physical"
    ]
    if len(found) != 1:
        sys.exit(f"{len(found)} Apple TVs found: set SMARTTUBE_TV to the identifier of one")
    return found[0]


def copy_journal(source, simulator):
    if source == "sim":
        data = run("xcrun", "simctl", "get_app_container", simulator, BUNDLE, "data").strip()
        shutil.copytree(Path(data) / JOURNAL, TARGET)
    else:
        run(
            "xcrun", "devicectl", "device", "copy", "from", "--device", apple_tv(),
            "--domain-type", "appDataContainer", "--domain-identifier", BUNDLE,
            "--source", JOURNAL, "--destination", str(TARGET),
        )


def main():
    source, simulator = sys.argv[1:3]
    if source not in ("tv", "sim"):
        sys.exit(__doc__)
    shutil.rmtree(TARGET, ignore_errors=True)
    TARGET.parent.mkdir(parents=True, exist_ok=True)
    try:
        copy_journal(source, simulator)
    except (subprocess.CalledProcessError, FileNotFoundError) as error:
        sys.exit(f"no journal copied: {getattr(error, 'stderr', None) or error}")
    for packed in TARGET.glob("*.z"):
        # Foundation's .zlib is a raw deflate stream, without the zlib header.
        packed.with_suffix("").write_bytes(zlib.decompress(packed.read_bytes(), wbits=-15))
        packed.unlink()
    for entry in json.loads((TARGET / "entries.json").read_text()):
        load = f"load {entry['load']} {entry['videoId']}" if "load" in entry else ""
        body = "kept" if any(TARGET.glob(f"{entry['id']:06d}-*")) else ""
        print(
            f"{entry['id']:>5} {entry['time']} {entry.get('status', '---')!s:>3} {entry['milliseconds']:>6} ms "
            f"{entry['bytes']:>8} B  {entry['endpoint']} [{entry['client']}] {load} {body} {entry.get('problem', '')}".rstrip()
        )
    print(f"\n{TARGET}")


main()
