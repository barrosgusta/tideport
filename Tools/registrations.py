#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Read-only build check. Never reset Launch Services or modify installed apps."""
from pathlib import Path
import plistlib
import re
import subprocess
import sys

HOSTS = ("io.github.barrosgusta.Tideport", "io.github.barrosgusta.Tideport.Dev")
WIDGETS = {host + ".Activity" for host in HOSTS}
LSREGISTER = Path("/System/Library/Frameworks/CoreServices.framework/Frameworks/"
                  "LaunchServices.framework/Support/lsregister")


def records(lines):
    """Stream the diagnostic dump without storing unrelated application records."""
    path = None
    seen = False
    for line in lines:
        if line.startswith("path:"):
            path = re.sub(r"\s+\(0x[0-9a-fA-F]+\)$", "", line[5:].strip())
        elif line.startswith("identifier:") and path:
            seen = True
            identifier = line.split(":", 1)[1].strip()
            if identifier in WIDGETS:
                yield identifier, Path(path)
            path = None
    if not seen:
        raise ValueError("Launch Services output was not recognized")


def registrations():
    # PlugInKit lists current matches. It can omit orphaned records after a volume rename.
    for identifier in sorted(WIDGETS):
        result = subprocess.run(["/usr/bin/pluginkit", "-mADv", "-i", identifier],
                                check=True, capture_output=True, text=True)
        for line in result.stdout.splitlines():
            if identifier in line:
                path = line.partition("/")[2].strip()
                if not path.endswith(".appex"):
                    raise ValueError("PlugInKit output was not recognized")
                yield identifier, Path("/" + path)
    # Optional OS diagnostic tool, never linked into either bundle.
    if not LSREGISTER.is_file():
        print("Warning: stale registration audit unavailable on this host.", file=sys.stderr)
        return
    with subprocess.Popen([LSREGISTER, "-dump"], stdout=subprocess.PIPE,
                          text=True, errors="replace") as process:
        yield from records(process.stdout)
        if process.wait():
            raise RuntimeError("Could not inspect Launch Services registrations")


def bundle_id(bundle):
    with (bundle / "Contents/Info.plist").open("rb") as stream:
        return plistlib.load(stream)["CFBundleIdentifier"]


def check(entries, build):
    paths = {identifier: set() for identifier in WIDGETS}
    problems = []
    for identifier, widget in entries:
        paths[identifier].add(widget.resolve())
    for widget in build.glob("**/*.app/Contents/PlugIns/TideportActivity.appex"):
        if bundle_id(widget) == HOSTS[0] + ".Activity":
            problems.append(f"Archive this loose release build: {widget.parents[2]}")
    for identifier, widgets in paths.items():
        if len(widgets) > 1:
            problems.append(f"Multiple registrations for {identifier}: " + ", ".join(map(str, sorted(widgets))))
        for widget in widgets:
            if not widget.is_dir() or len(widget.parents) < 3:
                problems.append(f"Stale registration: {widget}")
                continue
            host = widget.parents[2]
            if (host.suffix != ".app" or widget.parent != host / "Contents/PlugIns"
                    or not (host / "Contents/Info.plist").is_file()
                    or bundle_id(host) + ".Activity" != identifier or bundle_id(widget) != identifier):
                problems.append(f"Extension and parent app do not match: {widget}")
    return problems


if __name__ == "__main__":
    issues = check(registrations(), Path(__file__).resolve().parents[1] / "build")
    if issues:
        raise SystemExit("\n".join(issues))
    print("No conflicting Tideport Live Activity registrations or loose release widgets found.")
