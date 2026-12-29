"""Send workspace changes to the Waybar module over stdout."""
from collections import Counter
import json
import os
from pathlib import Path
import re
import socket
import subprocess
import sys
import time
from xml.etree import ElementTree

ICONS = Path("@icons@")
RUNTIME = Path(os.environ["XDG_RUNTIME_DIR"])
ALIASES = {
    "firefoxnightly": "firefoxbrowser", "firefox": "firefoxbrowser",
    "chromium": "googlechrome", "bravebrowser": "brave",
    "thunar": "files", "nautilus": "files", "dolphin": "files",
    "telegramdesktop": "telegram", "obs": "obsstudio", "nvim": "neovim",
}


def icon(app):
    name = re.sub("[^a-z0-9]", "", app.split(".")[-1])
    path = ICONS / (ALIASES.get(name, name)[:100] + ".svg")
    if path.is_file():
        # Simple Icons ships monochrome paths on a standard 24 x 24 canvas.
        root = ElementTree.parse(path)
        return "".join(f'<path d="{p.attrib["d"]}"/>' for p in root.findall("{*}path"))
    initial = name[:1].upper() or "?"
    return ('<rect x="2" y="2" width="20" height="20" rx="5" '
            'fill="none" stroke="white" stroke-width="2"/>'
            f'<text x="12" y="17" text-anchor="middle" font-size="15">{initial}</text>')


def render(number, counts):
    x = max(32, 12 * len(str(number)) + 8)
    parts = [f'<text x="{x // 2}" y="23" text-anchor="middle" font-size="19" fill="#fff5df">{number}</text>']
    for app, count in sorted(counts.items()):
        parts.append(f'<g transform="translate({x + 4} 4)">{icon(app)}</g>')
        x += 32
        if count > 1:
            parts.append(f'<text x="{x}" y="22" font-size="15">x{count}</text>')
            x += 13 + 10 * len(str(count))
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{x}" height="32" '
            'font-family="RobotoMono Nerd Font Mono,monospace" font-weight="500" fill="white">'
            + "".join(parts) + "</svg>")


def query(command):
    return json.loads(subprocess.check_output(["hyprctl", "-j", command], timeout=2))


def refresh(previous):
    groups = {w["id"]: Counter() for w in query("workspaces") if w["id"] > 0}
    for client in query("clients"):
        number = client["workspace"]["id"]
        if client["mapped"] and number in groups:
            app = client["class"] or client["initialClass"] or "?"
            groups[number][app.casefold()] += 1

    active = query("activeworkspace")["id"]
    for number in previous.keys() - groups.keys():
        print("remove", number)
    for position, number in enumerate(sorted(groups)):
        if previous.get(number) != groups[number]:
            print("set", number, position, render(number, groups[number]))
    print("focus", active, flush=True)
    return groups


def watch():
    changes = {"createworkspace", "destroyworkspace", "moveworkspace", "openwindow",
               "closewindow", "movewindow", "changeworkspaceid", "configreloaded",
               "monitoradded", "monitorremoved"}
    address = RUNTIME / "hypr" / os.environ["HYPRLAND_INSTANCE_SIGNATURE"] / ".socket2.sock"
    groups = {}
    while True:
        try:
            with socket.socket(socket.AF_UNIX) as sock:
                sock.connect(str(address))
                groups = refresh(groups)
                pending = b""
                while chunk := sock.recv(65536):
                    lines = (pending + chunk).split(b"\n")
                    pending = lines.pop()
                    changed = False
                    for line in lines:
                        event, _, data = line.decode(errors="replace").partition(">>")
                        if event in changes:
                            changed = True
                        elif event in ("workspace", "focusedmon"):
                            # Switching between existing spaces only changes the highlight.
                            number = data.rsplit(",", 1)[-1]
                            if number.isdecimal() and int(number) in groups:
                                print("focus", int(number), flush=True)
                            else:
                                changed = True
                    if changed:
                        time.sleep(0.015)
                        groups = refresh(groups)
        except BrokenPipeError:
            return
        except (OSError, subprocess.SubprocessError, ValueError, KeyError) as error:
            print(f"waybar-spaces: {error}", file=sys.stderr)
        time.sleep(1)


if __name__ == "__main__":
    watch()
