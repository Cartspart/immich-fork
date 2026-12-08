#!/usr/bin/env python3
"""Leak guard for this public fork: refuses anything that could identify your home, your tailnet or your accounts.

What it looks for (see PATTERNS): IP addresses, Tailscale names and keys, email addresses, MAC addresses, tokens and
private keys. A short list of harmless placeholders (documentation examples, the Android emulator's own addresses) is
allowed on purpose: .github/fork-guard/allow.txt, one exact string per line.

Modes
  scan.py --tree                 the fork's own files (fork code, docs, workflows)
  scan.py --paths DIR_OR_FILE..  any files or folders (used for CI results before they are published)
  scan.py --staged               lines added by the staged changes (git hook)
  scan.py --message FILE         a commit message (git hook)
  scan.py --history              every commit by the fork's authors, messages included

Exit status 0 = clean, 1 = something found (what and where is printed, never the whole line), 2 = usage error.
Only the Python standard library is used, so it runs anywhere.
"""
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = subprocess.run(["git", "-C", HERE, "rev-parse", "--show-toplevel"], capture_output=True, text=True).stdout.strip() or os.getcwd()

# Files and folders written for this fork (upstream's own files are not scanned in --tree mode).
FORK_PATHS = [
    "mobile/lib/fork", "mobile/fork_tailscale", "mobile/test/fork",
    "mobile/android/app/src/main/kotlin/app/alextran/immich/fork",
    ".github/fork-emulator", ".github/fork-guard", ".github/actions/fork-tailscale-aar",
]
FORK_GLOBS = [".github/workflows/fork-"]
FORK_AUTHORS = ["Immich Fork", "Cartspart", "fork-bot", "emulator-bot"]

SKIP_DIRS = {".git", "node_modules", "build", ".dart_tool"}
SKIP_SUFFIX = (".png", ".jpg", ".jpeg", ".gif", ".webp", ".aar", ".jar", ".apk", ".so", ".zip", ".ttf", ".otf", ".woff",
               ".woff2", ".mp4", ".webm", ".ico", ".sum")

IPV4 = re.compile(r"(?<![\w.])(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?![\w.])")
PATTERNS = [
    ("tailscale key", re.compile(r"tskey-[A-Za-z0-9_-]{6,}")),
    ("tailnet name", re.compile(r"\b[a-z0-9_-]+(?:\.[a-z0-9_-]+)*\.ts\.net\b", re.I)),
    ("tailscale ipv6", re.compile(r"\bfd7a:115c:a1e0:[0-9a-f:]*[0-9a-f]", re.I)),
    # The domain must start with a letter and end in letters: that keeps "libfoo@1.0.so" and version strings out.
    ("email address", re.compile(r"[\w.+-]+@[A-Za-z][\w-]*(?:\.[\w-]+)*\.[A-Za-z]{2,}\b(?!\.[A-Za-z0-9])")),
    ("mac address", re.compile(r"\b(?:[0-9a-f]{2}[:-]){5}[0-9a-f]{2}\b", re.I)),
    ("private key", re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----")),
    ("github token", re.compile(r"\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}")),
    ("cloud key", re.compile(r"\bAKIA[0-9A-Z]{16}\b|\bAIza[0-9A-Za-z_-]{30,}")),
]


ALLOW_PREFIXES = []


def load_allow():
    allow = set()
    path = os.path.join(HERE, "allow.txt")
    if os.path.exists(path):
        for line in open(path, encoding="utf-8"):
            line = line.strip()
            if line and not line.startswith("#"):
                if line.endswith("*"):
                    ALLOW_PREFIXES.append(line[:-1].lower())
                else:
                    allow.add(line.lower())
    return allow


ALLOW = load_allow()


def allowed(value):
    value = value.lower()
    return value in ALLOW or any(value.startswith(p) for p in ALLOW_PREFIXES)


def ip_ok(ip):
    if allowed(ip):
        return True
    a = [int(x) for x in ip.split(".")]
    # loopback, "this host", broadcast and the unspecified address say nothing about anyone
    return a[0] in (0, 127, 255) or (a[0] == 255)


def looks_like_version(line, match):
    """'1.2.3.4' inside a version string or dependency pin is not an address."""
    before = line[max(0, match.start() - 12):match.start()].lower()
    return bool(re.search(r"(version|v|ver|==|>=|<=|\^|~|@)\s*$", before))


def scan_text(text, label):
    """Yields (label, line number, kind, found) without ever printing the whole line."""
    for number, line in enumerate(text.splitlines(), 1):
        for m in IPV4.finditer(line):
            if not ip_ok(m.group(0)) and not looks_like_version(line, m):
                yield label, number, "ip address", m.group(0)
        for kind, pattern in PATTERNS:
            for m in pattern.finditer(line):
                found = m.group(0)
                if allowed(found):
                    continue
                if kind == "email address" and found.lower().endswith(("@example.com", "@example.org")):
                    continue
                yield label, number, kind, found


def read(path):
    try:
        if path.lower().endswith(SKIP_SUFFIX) or os.path.getsize(path) > 5_000_000:
            return ""
        with open(path, "rb") as f:
            data = f.read()
        if b"\0" in data[:4096]:
            return ""
        return data.decode("utf-8", "replace")
    except OSError:
        return ""


def walk(path):
    if os.path.isfile(path):
        yield path
        return
    for base, dirs, files in os.walk(path):
        dirs[:] = [d for d in dirs if d not in SKIP_DIRS]
        for name in files:
            yield os.path.join(base, name)


def tree_files():
    for p in FORK_PATHS:
        full = os.path.join(ROOT, p)
        if os.path.exists(full):
            yield from walk(full)
    for prefix in FORK_GLOBS:
        folder = os.path.join(ROOT, os.path.dirname(prefix))
        stem = os.path.basename(prefix)
        if os.path.isdir(folder):
            for name in os.listdir(folder):
                if name.startswith(stem):
                    yield os.path.join(folder, name)
    # The repo's top-level docs the fork touches
    for name in ("mobile/lib/fork/FORK_CHANGES.md",):
        full = os.path.join(ROOT, name)
        if os.path.exists(full):
            yield full


def added_lines(diff):
    """(file, text of added lines) pairs from a unified diff."""
    current, buf = None, []
    for line in diff.splitlines():
        if line.startswith("+++ "):
            if current is not None:
                yield current, "\n".join(buf)
            current, buf = line[6:] if line.startswith("+++ b/") else line[4:], []
        elif line.startswith("+") and not line.startswith("+++"):
            buf.append(line[1:])
    if current is not None:
        yield current, "\n".join(buf)


def git(*args):
    return subprocess.run(["git", "-C", ROOT, *args], capture_output=True, text=True, errors="replace").stdout


def findings_for(mode, args):
    if mode == "--tree":
        for path in tree_files():
            yield from scan_text(read(path), os.path.relpath(path, ROOT))
    elif mode == "--paths":
        for target in args:
            for path in walk(target):
                yield from scan_text(read(path), path)
    elif mode == "--staged":
        for name, text in added_lines(git("diff", "--cached", "--unified=0", "--no-color")):
            if not name.lower().endswith(SKIP_SUFFIX):
                yield from scan_text(text, name)
    elif mode == "--message":
        yield from scan_text(read(args[0]), "commit message")
    elif mode == "--history":
        authors = []
        for a in FORK_AUTHORS:
            authors += ["--author", a]
        out = git("log", "--all", "-p", "--unified=0", "--no-color", "--format=@@COMMIT %H%n%B%n@@END", *authors)
        commit = ""
        for block in out.split("@@COMMIT ")[1:]:
            sha, _, rest = block.partition("\n")
            message, _, diff = rest.partition("@@END")
            commit = sha[:10]
            yield from scan_text(message, f"message of {commit}")
            for name, text in added_lines(diff):
                if not name.lower().endswith(SKIP_SUFFIX):
                    yield from scan_text(text, f"{commit}:{name}")
    else:
        print(__doc__)
        sys.exit(2)


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    mode, args = sys.argv[1], sys.argv[2:]
    if mode in ("--paths", "--message") and not args:
        print(__doc__)
        return 2
    bad = list(findings_for(mode, args))
    for label, number, kind, found in bad:
        # Show only the first and last character of the value: enough to find it, not enough to copy it.
        hint = found[0] + "..." + found[-1] if len(found) > 4 else "..."
        print(f"LEAK GUARD: {kind} at {label}:{number} ({hint}, {len(found)} chars)")
    if bad:
        print(f"\n{len(bad)} possible leak(s). Remove them, or if one is a harmless placeholder add it to "
              f".github/fork-guard/allow.txt.")
        return 1
    print("Leak guard: clean.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
