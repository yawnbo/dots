"""Hyprland media keys and a single, replaceable Mako indicator."""

import bisect
import fcntl
import json
import os
from pathlib import Path
import subprocess
import sys

RUNTIME = Path(os.environ["XDG_RUNTIME_DIR"])
PANEL = Path("/sys/class/backlight/apple-panel-bl")
# Perceptual steps in panel units, with five extra steps below minimum.
LEVELS = (1, 2, 3, 4, 6, 8, 11, 15, 20, 27, 36, 48, 63, 82, 105, 134, 170, 215, 270, 335, 410)
DIM = (0.22, 0.32, 0.44, 0.60, 0.78)


def run(*args):
    return subprocess.check_output(args, text=True).strip()


def show(title, percent):
    run("notify-send", "-a", "Controls", "-e", "-t", "1200",
        "-h", "string:x-canonical-private-synchronous:desktop-control",
        "-h", f"int:value:{percent}", title)


def audio(action):
    mic = action == "mic"
    target = "@DEFAULT_AUDIO_SOURCE@" if mic else "@DEFAULT_AUDIO_SINK@"
    if action in ("mic", "mute"):
        run("wpctl", "set-mute", target, "toggle")
    else:
        run("wpctl", "set-volume", "-l", "1", target, "5%+" if action == "volume-up" else "5%-")
    value = run("wpctl", "get-volume", target)
    percent = round(float(value.split()[1]) * 100)
    label = "Microphone" if mic else "Volume"
    if "[MUTED]" in value:
        show(f"{label}   ·   Muted", 0)
    else:
        show(f"{label}   ·   {percent}%", percent)


def dim(index):
    # Apply the extra dimming only to the laptop panel. Leave other outputs alone.
    path = ""
    if index < 0:
        panel = next(m for m in json.loads(run("hyprctl", "-j", "monitors")) if m["name"] == "eDP-1")
        shader = RUNTIME / f"panel-dim{index}.frag"
        shader.write_text(f"""#version 300 es
precision highp float;
in vec2 v_texcoord;
uniform sampler2D tex;
uniform int wl_output;
out vec4 color;
void main() {{
    color = texture(tex, v_texcoord);
    if (wl_output == {panel['id']}) color.rgb *= {DIM[index]};
}}
""")
        path = str(shader)
    run("hyprctl", "eval", "hl.config({decoration={screen_shader=" + json.dumps(path) + "}})")


def brightness(up):
    maximum = int((PANEL / "max_brightness").read_text())
    current = int((PANEL / "brightness").read_text())
    levels = [level for level in LEVELS if level < maximum] + [maximum]
    shader = json.loads(run("hyprctl", "-j", "getoption", "decoration:screen_shader"))["str"]
    own = next((i for i in range(-len(DIM), 0) if shader == str(RUNTIME / f"panel-dim{i}.frag")), 0)

    if own and current <= 1:
        index = max(-len(DIM), own + (1 if up else -1))
    elif up:
        index = min(len(levels) - 1, bisect.bisect_right(levels, current))
    else:
        index = bisect.bisect_left(levels, current) - 1

    if index < 0 and not own and shader not in ("", "[[EMPTY]]"):
        show("Brightness   ·   Minimum", 0)
        return
    if index != own and (own or index < 0):
        dim(min(index, 0))
    target = levels[max(0, index)]
    if target != current:
        run("busctl", "call", "org.freedesktop.login1", "/org/freedesktop/login1/session/auto",
            "org.freedesktop.login1.Session", "SetBrightness", "ssu", "backlight", PANEL.name, str(target))
    percent = round(100 * (index + len(DIM)) / (len(levels) - 1 + len(DIM)))
    label = f"Extra dim   ·   {-index}/{len(DIM)}" if index < 0 else f"Brightness   ·   {percent}%"
    show(label, percent)


if __name__ == "__main__":
    action = sys.argv[1]
    # Drop overlapping repeats instead of queuing changes after key release.
    with (RUNTIME / "desktop-control.lock").open("w") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            sys.exit(0)
        if action in ("brighter", "dimmer"):
            brightness(action == "brighter")
        elif action in ("mute", "mic", "volume-up", "volume-down"):
            audio(action)
        else:
            sys.exit("Unknown control")
