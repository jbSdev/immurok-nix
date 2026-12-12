---
name: using-imk
description: Use before running anything on Linux that triggers an immurok fingerprint touch — sudo, SSH signing (git push/pull/fetch/clone over SSH, ssh, scp, sftp, rsync), or reading an imk:// secret. Wrap it in `imk run --agent --` so the user sees what they are approving.
---

# Using imk (immurok fingerprint key, Linux)

The user has an immurok fingerprint key. sudo, polkit, SSH signing and
`imk://` secrets are gated by a touch on the device. If you run such a command
bare, the key just blinks with no explanation. Wrap it so a dialog shows the
exact command being approved:

```sh
imk run --agent -- <command>
```

## Detect

- `command -v imk` succeeds, and
- `test -S /run/immurok/pam.sock` (the daemon is running).

If either fails, run commands normally; the password fallback applies.

## What to wrap

| Situation | Command |
|---|---|
| Privileged command | `imk run --agent -- sudo <cmd>` |
| Several privileged steps | `imk run --agent -- sudo bash -c '<step1> && <step2>'` (one touch covers one sudo) |
| Git over SSH | `imk run --agent -- git push` |
| ssh / scp / sftp / rsync | `imk run --agent -- ssh host <cmd>` |
| One-time code or API secret | `imk run --agent -- imk get imk://otp/<name>` (or `imk://api/<name>`) |

## Timing

One touch approves the shown command and opens a short window: the first
`sudo` within about 10 seconds, and SSH signing / secret reads within the
device's rolling 10 second cooldown. Put slow work outside the wrap:

```sh
make build && imk run --agent -- sudo make install
```

## Results

- Exit 77: the user rejected or the 30 s dialog timed out. **Stop. Do not
  retry and do not run the bare command.** Ask the user what they want.
- Exit 78: no SSH key on the device for this host. Tell the user.
- `BUSY`: another approval is in progress; wait ~5 s, retry once.
- `ERROR` / `NOT_CONNECTED` / `NOT_VERIFIED`: the key is off, out of range,
  or not paired. Tell the user; don't fall back silently.
- `ERROR:NOT_FOUND`: wrong secret name (names are case-sensitive). List
  them with `imk list api` / `imk list otp`.

## Don't

- Don't wrap read-only commands, commands the user runs themselves, or
  anything already inside a wrap (nesting asks for a second touch).
- Don't wrap in CI, cron or other unattended contexts — nobody can touch.
- Never put a literal secret in the wrapped command: the dialog shows the
  command verbatim. Use `imk://` references instead.

## Troubleshooting

- Daemon log: `journalctl -u immurok-daemon` (and `/var/log/immurok/daemon.log`).
- Dialogs come from the `immurok-session-agent` user service:
  `systemctl --user status immurok-session-agent`.
- sudo asked for a password after a touch: two separate sudo calls, the
  window expired, or the key is disconnected.
