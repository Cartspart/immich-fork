#!/usr/bin/env python3
"""Drives the fork's app on a running Android emulator through adb (CI only; standard library only).

It reads the screen with `uiautomator dump` (Flutter exposes its labels to it), taps and swipes with `adb input`, and
saves screenshots, screen texts, logcat and a summary into the output folder, which the workflow uploads. It never
needs a special test build: any APK works. The app's own diagnostic lines are read from logcat (`FORKDIAG`, printed
when the APK is built with --dart-define=FORK_DIAG_STDOUT=true).

Usage: drive.py <scenario: smoke|sorter-stress> <server-url> <out-dir> [--swipes N]
"""
import argparse
import os
import re
import subprocess
import sys
import time
import xml.etree.ElementTree as ET

PKG = "app.alextran.immich"
EMAIL = "test@example.com"
PASSWORD = "TestPass12345"


class Driver:
    def __init__(self, out):
        self.out = out
        self.shots = 0
        os.makedirs(out, exist_ok=True)
        self.notes = []

    # ---------------------------------------------------------------- adb
    def adb(self, *args, check=False, timeout=60):
        r = subprocess.run(["adb", *args], capture_output=True, text=True, timeout=timeout)
        if check and r.returncode != 0:
            raise RuntimeError(f"adb {' '.join(args)} failed: {r.stderr}")
        return r.stdout

    def note(self, text):
        print(text, flush=True)
        self.notes.append(text)

    # ---------------------------------------------------------------- screen
    def shot(self, name):
        self.shots += 1
        path = os.path.join(self.out, f"{self.shots:03d}_{name}.png")
        with open(path, "wb") as f:
            f.write(subprocess.run(["adb", "exec-out", "screencap", "-p"], capture_output=True, timeout=60).stdout)

    def nodes(self, retries=4):
        """Visible UI nodes: (text, content-desc, class, clickable, (cx, cy), bounds, password)."""
        for _ in range(retries):
            self.adb("shell", "uiautomator", "dump", "/sdcard/ui.xml")
            xml = self.adb("shell", "cat", "/sdcard/ui.xml")
            try:
                root = ET.fromstring(xml[xml.index("<"):])
            except Exception:
                time.sleep(1)
                continue
            found = []
            for n in root.iter("node"):
                m = re.match(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", n.get("bounds", ""))
                if not m:
                    continue
                x1, y1, x2, y2 = map(int, m.groups())
                found.append((n.get("text", ""), n.get("content-desc", ""), n.get("class", ""),
                              n.get("clickable") == "true", ((x1 + x2) // 2, (y1 + y2) // 2), (x1, y1, x2, y2),
                              n.get("password") == "true"))
            if found:
                return found
            time.sleep(1)
        return []

    def labels(self, nodes=None):
        return [t or d for t, d, *_ in (nodes or self.nodes()) if (t or d)]

    def find(self, pattern, nodes=None):
        rx = re.compile(pattern, re.I)
        for node in nodes or self.nodes():
            if rx.search(node[0]) or rx.search(node[1]):
                return node
        return None

    def tap_xy(self, x, y):
        self.adb("shell", "input", "tap", str(x), str(y))

    def tap(self, pattern, wait=1.0, nodes=None):
        node = self.find(pattern, nodes)
        if node is None:
            return False
        self.tap_xy(*node[4])
        time.sleep(wait)
        return True

    def type_text(self, text):
        self.adb("shell", "input", "text", text.replace(" ", "%s"))

    def screen_size(self):
        m = re.search(r"(\d+)x(\d+)", self.adb("shell", "wm", "size"))
        return (int(m.group(1)), int(m.group(2))) if m else (1080, 2400)

    # ---------------------------------------------------------------- app
    def alive(self):
        return bool(self.adb("shell", "pidof", PKG).strip())

    def launch(self):
        self.adb("shell", "monkey", "-p", PKG, "-c", "android.intent.category.LAUNCHER", "1")
        time.sleep(6)

    def memory_mb(self):
        out = self.adb("shell", "dumpsys", "meminfo", PKG)
        m = re.search(r"TOTAL PSS:\s+(\d+)", out) or re.search(r"TOTAL\s+(\d+)", out)
        return int(m.group(1)) // 1024 if m else None

    def fill(self, field, value):
        self.tap_xy(*field[4])
        time.sleep(0.5)
        self.adb("shell", "input", "keyevent", "KEYCODE_MOVE_END")
        for _ in range(60):
            self.adb("shell", "input", "keyevent", "KEYCODE_DEL")
        self.type_text(value)
        self.adb("shell", "input", "keyevent", "KEYCODE_BACK")  # hide the keyboard
        time.sleep(0.5)

    def login(self, server_url):
        """A forgiving state machine: it works out which login screen it is on from what it can see (one dump per step)."""
        done_server = done_credentials = False
        for step in range(30):
            nodes = self.nodes()
            labels = self.labels(nodes)
            fields = sorted((n for n in nodes if "EditText" in n[2]), key=lambda n: n[4][1])
            self.note(f"[login {step}] labels={labels[:12]} fields={len(fields)}")
            self.shot(f"login_{step}")
            if not self.alive():
                raise RuntimeError("The app is not running (crashed during login?)")
            if self.find(r"^Albums(\n|$)", nodes) and self.find(r"^(Photos|Search)(\n|$)", nodes):
                self.note("Logged in (main screen visible)")
                return True
            on_login = bool(self.find(r"^(Login|Log in|Sign in)$", nodes))
            if fields and on_login and not done_credentials:
                # The email field comes first, the password field second (or is flagged as a password).
                password = next((f for f in fields if f[6]), fields[-1])
                email = next((f for f in fields if f is not password), None)
                if email is not None:
                    self.fill(email, EMAIL)
                self.fill(password, PASSWORD)
                done_credentials = True
                nodes = self.nodes()
            elif fields and not on_login and not done_server and len(fields) == 1:
                self.fill(fields[0], server_url)
                done_server = True
                nodes = self.nodes()
            for pattern in (r"^Wait$", r"^(Allow|While using)", r"^(Login|Log in|Sign in)$", r"^(Next|Connect|Continue|Get started|Start)$",
                            r"^(Skip|Not now|Later|Done|OK|Got it|Close|Dismiss)$"):
                if self.tap(pattern, wait=4, nodes=nodes):
                    break
            else:
                time.sleep(3)
        return False

    def scroll_swipe(self, direction="left", ms=120):
        w, h = self.screen_size()
        y = int(h * 0.35)
        a, b = (int(w * 0.85), int(w * 0.15)) if direction == "left" else (int(w * 0.15), int(w * 0.85))
        self.adb("shell", "input", "swipe", str(a), str(y), str(b), str(y), str(ms))

    def open_sorter(self):
        self.tap(r"^Albums(\n|$)", wait=2)
        self.shot("albums_tab")
        if not self.tap(r"Album sorter", wait=3):
            return False
        self.shot("sorter_setup")
        for _ in range(3):
            if self.tap(r"Start sorting", wait=4):
                self.shot("sorter_running")
                return True
            time.sleep(2)
        return False

    # ---------------------------------------------------------------- results
    def collect_logs(self):
        log = self.adb("logcat", "-d", "-v", "time", timeout=120)
        with open(os.path.join(self.out, "logcat_full.txt"), "w") as f:
            f.write(log)
        diag = [l.split("FORKDIAG ", 1)[1] for l in log.splitlines() if "FORKDIAG " in l]
        with open(os.path.join(self.out, "app_diagnostics.txt"), "w") as f:
            f.write("\n".join(diag))
        crash = [l for l in log.splitlines()
                 if re.search(r"FATAL EXCEPTION|Fatal signal|ANR in", l)
                 or (PKG in l and re.search(r"has died|killed|OutOfMemory|lowmemorykiller", l))]
        with open(os.path.join(self.out, "crash_lines.txt"), "w") as f:
            f.write("\n".join(crash))
        return diag, crash


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("scenario", choices=["smoke", "sorter-stress"])
    ap.add_argument("server_url")
    ap.add_argument("out")
    ap.add_argument("--swipes", type=int, default=150)
    args = ap.parse_args()

    d = Driver(args.out)
    verdict, details = "PASS", []
    try:
        for perm in ("READ_MEDIA_IMAGES", "READ_MEDIA_VIDEO", "POST_NOTIFICATIONS"):
            d.adb("shell", "pm", "grant", PKG, f"android.permission.{perm}")
        d.launch()
        time.sleep(10)
        d.shot("launched")
        if not d.login(args.server_url):
            raise RuntimeError("Could not get past the login screens (see the screenshots and login_* notes)")
        d.shot("main")

        if args.scenario == "sorter-stress":
            if not d.open_sorter():
                raise RuntimeError("Could not open the album sorter")
            memory = []
            for i in range(1, args.swipes + 1):
                d.scroll_swipe("left", ms=100 if i % 3 else 60)
                time.sleep(0.15)
                if i % 25 == 0:
                    mb = d.memory_mb()
                    memory.append((i, mb))
                    d.note(f"swipe {i}: app memory {mb} MB, alive={d.alive()}")
                    d.shot(f"sorter_{i}")
                if not d.alive():
                    raise RuntimeError(f"The app died after {i} swipes")
            details.append("memory (swipes, MB): " + ", ".join(f"{i}:{m}" for i, m in memory))
    except Exception as e:  # noqa: BLE001 - the verdict is the point
        verdict = "FAIL"
        details.append(str(e))
        try:
            d.shot("failure")
        except Exception:
            pass

    diag, crash = d.collect_logs()
    if crash:
        verdict = "FAIL"
        details.append(f"{len(crash)} crash/memory lines in logcat (crash_lines.txt)")
    mem_lines = [l for l in diag if "mem rss=" in l]
    if mem_lines:
        details.append("first memory line: " + mem_lines[0].strip())
        details.append("last memory line: " + mem_lines[-1].strip())

    summary = [f"## Emulator test `{args.scenario}`: **{verdict}**", ""] + [f"- {x}" for x in details]
    summary += ["", "Crash lines:"] + [f"    {l}" for l in crash[:10]]
    summary += ["", "<details><summary>Steps</summary>", "", "```"] + d.notes[-60:] + ["```", "</details>"]
    with open(os.path.join(args.out, "summary.md"), "w") as f:
        f.write("\n".join(summary))
    print("\n".join(summary))
    return 0 if verdict == "PASS" else 1


if __name__ == "__main__":
    sys.exit(main())
