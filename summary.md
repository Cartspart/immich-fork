## Emulator test `tailscale`: **PASS**

- first memory line: 2026-12-08T00:58:38.449772Z|app|mem rss=238MB max=238MB imageCache=0MB items=0 live=0
- last memory line: 2026-12-08T00:58:38.449772Z|app|mem rss=238MB max=238MB imageCache=0MB items=0 live=0

Checks:
- ok: Tailscale page opens
- ok: node starts and offers the sign-in link
- ok: no key material is stored in clear text
- ok: app still alive

Crash lines:

<details><summary>Steps</summary>

```
[login 0] labels=['Next', 'Settings', 'v3.4.2', ' ', 'Logs'] fields=1
[login 1] labels=['http://<ip>:2283', 'Login', 'Back', 'v3.4.2', ' ', 'Logs'] fields=2
[login 2] labels=['View options', 'Backup', 'Logged in as CI Test\nC', 'Sun, Mar 2, 2025', 'Sat, Mar 1, 2025', 'Fri, Feb 28, 2025', 'Thu, Feb 27, 2025', 'Wed, Feb 26, 2025', 'Photos\nTab 1 of 4', 'Search\nTab 2 of 4', 'Albums\nTab 3 of 4', 'Library\nTab 4 of 4'] fields=0
Logged in (main screen visible)
[check] ok   Tailscale page opens
[tailscale] ['Sign-in needed', 'Connect through Tailscale\nUse your tailnet for the server address', 'Sign in with Tailscale']
[check] ok   node starts and offers the sign-in link
[disk] 1 file(s) in the state folder: sealed/2c53028feb815ed2f895b1ba5db9be139dfd02b1c67e2667d94d6acb3a257e2e.sealed
[check] ok   no key material is stored in clear text
[check] ok   app still alive
```
</details>