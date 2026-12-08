#!/usr/bin/env python3
"""Drives the fork's app on a running Android emulator through adb (CI only; standard library only).

It reads the screen with `uiautomator dump` (Flutter exposes its labels to it), taps and swipes with `adb input`, and
saves screenshots, screen texts, logcat and a summary into the output folder, which the workflow uploads. It never
needs a special test build: any APK works. The app's own diagnostic lines are read from logcat (`FORKDIAG`, printed
when the APK is built with --dart-define=FORK_DIAG_STDOUT=true).

Usage: drive.py <scenario: smoke|view-menu|sorter|all-ui|tailscale|sorter-stress> <server-url> <out-dir> [--swipes N] [--photos N]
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
        self.checks = []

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

    # ---------------------------------------------------------------- checks
    def check(self, name, ok, detail=""):
        """Records one assertion: the scenario carries on, the summary lists every pass and fail."""
        self.checks.append((name, bool(ok), detail))
        self.note(f"[check] {'ok  ' if ok else 'FAIL'} {name} {detail}".rstrip())
        if not ok:
            self.shot("check_failed_" + re.sub(r"\W+", "_", name)[:30])
        return bool(ok)

    def visible(self, pattern, nodes=None):
        return self.find(pattern, nodes) is not None

    def back(self, wait=1.5):
        self.adb("shell", "input", "keyevent", "KEYCODE_BACK")
        time.sleep(wait)

    def menu_is_open(self, nodes=None):
        nodes = nodes or self.nodes()
        return self.visible(r"^Group$", nodes) and self.visible(r"^Filter", nodes)

    def open_view_menu(self):
        if not self.tap(r"^View options$", wait=1.2):
            return False
        return self.menu_is_open()

    def first_date_label(self):
        for label in self.labels():
            if re.match(r"^(Mon|Tue|Wed|Thu|Fri|Sat|Sun), ", label):
                return label
        return None

    def counter(self, nodes=None):
        """The sorter's app-bar title '3 / 35' as (index, total), or None."""
        for label in self.labels(nodes):
            m = re.match(r"^(\d+) / (\d+)$", label.strip())
            if m:
                return int(m.group(1)), int(m.group(2))
        return None

    def open_setup(self):
        self.tap(r"^Albums(\n|$)", wait=2)
        if not self.tap(r"Album sorter", wait=3):
            return False
        return self.visible(r"Start sorting", self.nodes())

    def start_session(self):
        """Taps Start sorting and returns the counter once the carousel shows it (None if it never does)."""
        for _ in range(3):
            self.tap(r"Start sorting", wait=4)
            for _ in range(5):
                c = self.counter()
                if c:
                    return c
                time.sleep(2)
        return None

    def leave_session(self):
        for _ in range(3):
            self.back()
            if self.visible(r"Start sorting", self.nodes()):
                return True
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


def scenario_view_menu(d):
    """The timeline's View menu: opens, toggles shut on a second press, closes on an outside tap, and re-sorts."""
    w, h = d.screen_size()
    d.check("menu opens", d.open_view_menu())
    d.shot("menu_open")
    d.tap(r"^View options$", wait=1.2)
    d.check("second press on the button closes it", not d.menu_is_open())
    d.check("menu opens again", d.open_view_menu())
    d.adb("shell", "input", "tap", str(w // 2), str(int(h * 0.7)))
    time.sleep(1.5)
    closed = not d.menu_is_open()
    d.check("a tap outside closes it", closed)
    if not d.visible(r"^View options$", d.nodes()):  # the tap may have opened a photo: get back to the timeline
        d.note("outside tap went through to the page below (photo opened); going back")
        d.back()
    before = d.first_date_label()
    d.check("timeline shows dates", before is not None, str(before))
    d.check("menu opens a third time", d.open_view_menu())
    d.tap(r"^Sort$", wait=1.5)
    d.shot("sort_choices")
    d.check("sort sheet lists the options", d.visible(r"^Sort by$", d.nodes()) and d.visible(r"oldest first", d.nodes()))
    d.tap(r"^Date taken \(oldest first\)", wait=2.5)
    d.shot("sorted_oldest")
    after = d.first_date_label()
    d.check("oldest-first changes the first date", after is not None and after != before, f"{before} -> {after}")
    if d.open_view_menu():  # put the default order back
        d.tap(r"^Sort$", wait=1.5)
        d.tap(r"^Date taken \(newest first\)", wait=2.5)
    d.check("newest-first restores the first date", d.first_date_label() == before, str(d.first_date_label()))


def open_tailscale_page(d):
    """Photos tab -> profile picture -> Settings -> Networking -> Tailscale. Returns True when the Tailscale page is open."""
    d.tap(r"^Logged in as", wait=2)
    d.shot("profile_menu")
    if not d.tap(r"^Settings", wait=2.5):
        return False
    d.shot("settings")
    if not d.tap(r"^Networking", wait=2.5):
        return False
    w, h = d.screen_size()
    for _ in range(8):  # the tile is near the top of the Networking screen; scroll in case it is not in view
        if d.visible(r"^Tailscale", d.nodes()):
            break
        d.adb("shell", "input", "swipe", str(w // 2), str(int(h * 0.75)), str(w // 2), str(int(h * 0.25)), "300")
        time.sleep(0.6)
    d.shot("networking")
    if not d.tap(r"^Tailscale", wait=2.5):
        return False
    return d.visible(r"Connect through Tailscale", d.nodes())


def check_tailscale_state_on_disk(d):
    """The node's secret keys may only ever be stored encrypted.

    Reads the app's private folder through `adb root` (the google_apis emulator image allows it) and looks for the markers
    Tailscale writes next to a key. Anything found in clear text fails the run. Only file names and sizes are noted, never
    contents. Skipped, not failed, when the folder cannot be read."""
    d.adb("root")
    time.sleep(2)
    base = f"/data/data/{PKG}/no_backup/fork_tailscale"
    listing = d.adb("shell", "find", base, "-type", "f", "-exec", "ls", "-l", "{}", "+")
    files = [l.split()[-1] for l in listing.splitlines() if l.strip().startswith("-")]
    if not files:
        d.note("[disk] the state folder could not be read (no root on this image?): check skipped")
        return
    d.note(f"[disk] {len(files)} file(s) in the state folder: " + ", ".join(f.replace(base + "/", "") for f in files[:12]))
    # Only the PRIVATE forms: the public keys of other devices ("nodekey:...", "discokey:...") are not secret.
    markers = "privkey:|PrivateNodeKey|OldPrivateNodeKey|PrivateMachineKey"
    clear = []
    for f in files:
        # One string, quoted: the device shell would otherwise treat the "|" in the pattern as a pipe.
        hits = d.adb("shell", f"grep -a -c -E '{markers}' '{f}'").strip()
        if hits.isdigit() and int(hits) > 0:
            clear.append(f.replace(base + "/", ""))
    d.check("no key material is stored in clear text", not clear, ", ".join(clear))


def scenario_tailscale(d):
    """The embedded Tailscale node: starts inside the app on Android and reaches Tailscale's servers.

    No Tailscale account is needed: a fresh device that is not signed in must end up offering the sign-in link, which only
    happens when the Go library loaded, its encrypted state store and DNS/network discovery work, and the control server
    answered. (Reaching a real tailnet needs an auth key: see the README.)"""
    if not d.check("Tailscale page opens", open_tailscale_page(d)):
        return
    d.shot("tailscale_off")
    # The in-memory log makes a failure explainable from the screenshots and the step notes.
    d.tap(r"^Keep a network log", wait=1.5)
    d.tap(r"^Connect through Tailscale", wait=2)
    ok = False
    deadline = time.time() + 120
    last = None
    while time.time() < deadline:
        nodes = d.nodes()
        texts = [l for l in d.labels(nodes) if re.search(r"Connect|Sign|Getting|Problem|Waiting|not available|Off", l)]
        if texts != last:
            d.note(f"[tailscale] {texts[:6]}")
            last = texts
        if d.visible(r"^Sign in with Tailscale$", nodes):
            ok = True
            break
        if d.visible(r"^Problem$", nodes) or d.visible(r"Not available in this build", nodes):
            break
        time.sleep(3)
    d.shot("tailscale_after_enable")
    d.check("node starts and offers the sign-in link", ok)
    # Show the scrubbed network log in the notes, whatever the outcome.
    if d.tap(r"^Show network log", wait=1.5):
        d.shot("tailscale_log")
        for line in d.labels()[:40]:
            if len(line) > 30:
                d.note("[tailscale log] " + line[:200])
    check_tailscale_state_on_disk(d)
    d.check("app still alive", d.alive())


def scenario_sorter(d, photos):
    """The album sorter: counts, 'Only unsorted photos', quick swipes, filing without losing photos, undo."""
    unsorted = photos - 25 if photos >= 25 else photos  # what seed_server.sh leaves out of every album
    if not d.check("setup page opens", d.open_setup()):
        return
    d.shot("setup")
    # The option may be remembered from an earlier run, so run once as found and once toggled, then compare.
    first = d.start_session()
    d.check("session starts", first is not None, str(first))
    if first is None:
        return
    d.shot("session_a")
    d.check("session ends cleanly", d.leave_session())
    d.tap(r"Only unsorted photos", wait=1)
    second = d.start_session()
    d.check("session starts with the option toggled", second is not None, str(second))
    if second is None:
        return
    totals = sorted([first[1], second[1]])
    d.check("'Only unsorted photos' changes the count", totals[0] != totals[1], f"{first[1]} vs {second[1]}")
    d.check("all photos are counted", totals[1] == photos, f"{totals[1]} (expected {photos})")
    d.check("only unsorted photos are counted", totals[0] == unsorted, f"{totals[0]} (expected {unsorted})")
    # Make sure the carousel is on the 'unsorted only' run for the rest.
    if second[1] != totals[0]:
        d.leave_session()
        d.tap(r"Only unsorted photos", wait=1)
        second = d.start_session()
        if second is None:
            d.check("restart on unsorted only", False)
            return
    total = second[1]
    # Quick swipes, one after the other without waiting for the page to settle.
    start = d.counter()[0]
    for _ in range(4):
        d.scroll_swipe("left", ms=60)
        time.sleep(0.05)
    time.sleep(1.5)
    now = d.counter()
    d.check("quick swipes advance several photos", now is not None and now[0] - start >= 3, f"{start} -> {now[0] if now else None}")
    d.shot("after_quick_swipes")
    d.scroll_swipe("right", ms=80)
    time.sleep(1.2)
    back = d.counter()
    d.check("swiping back goes one photo back", back is not None and now is not None and back[0] == now[0] - 1, f"{now} -> {back}")
    # File one photo into an album: it must not vanish from the carousel.
    idx = back[0]
    if d.tap(r"^Cats", wait=2.5):
        after = d.counter()
        d.shot("after_filing")
        d.check("filing moves on to the next photo", after is not None and after[0] == idx + 1, f"{idx} -> {after}")
        d.check("the total does not shrink after filing", after is not None and after[1] == total, f"{total} -> {after[1] if after else None}")
        if d.tap(r"^Undo$", wait=2):
            undone = d.counter()
            d.check("undo returns to the filed photo", undone is not None and undone[0] == idx, f"{after} -> {undone}")
    else:
        d.check("album chip 'Cats' found", False, str(d.labels()[:20]))
    d.check("app still alive", d.alive())


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("scenario", choices=["smoke", "view-menu", "sorter", "all-ui", "tailscale", "sorter-stress"])
    ap.add_argument("server_url")
    ap.add_argument("out")
    ap.add_argument("--swipes", type=int, default=150)
    ap.add_argument("--photos", type=int, default=60)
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

        if args.scenario in ("view-menu", "all-ui"):
            scenario_view_menu(d)
        if args.scenario == "all-ui":
            for _ in range(3):  # back to the Photos tab for the next scenario
                if d.visible(r"^View options$", d.nodes()):
                    break
                d.back()
        if args.scenario == "tailscale":
            scenario_tailscale(d)
        if args.scenario in ("sorter", "all-ui"):
            scenario_sorter(d, args.photos)
        elif args.scenario == "view-menu":
            pass
        elif args.scenario == "sorter-stress":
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

    failed = [c for c in d.checks if not c[1]]
    if failed:
        verdict = "FAIL"
        details.append(f"{len(failed)} of {len(d.checks)} checks failed")
    summary = [f"## Emulator test `{args.scenario}`: **{verdict}**", ""] + [f"- {x}" for x in details]
    summary += ["", "Checks:"] + [f"- {'ok' if ok else '**FAIL**'}: {n} {x}".rstrip() for n, ok, x in d.checks]
    summary += ["", "Crash lines:"] + [f"    {l}" for l in crash[:10]]
    summary += ["", "<details><summary>Steps</summary>", "", "```"] + d.notes[-120:] + ["```", "</details>"]
    with open(os.path.join(args.out, "summary.md"), "w") as f:
        f.write("\n".join(summary))
    print("\n".join(summary))
    return 0 if verdict == "PASS" else 1


if __name__ == "__main__":
    sys.exit(main())
