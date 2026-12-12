# immurok-nix

[![check](https://github.com/jbSdev/immurok-nix/actions/workflows/check.yml/badge.svg)](https://github.com/jbSdev/immurok-nix/actions/workflows/check.yml)
[![License: Apache-2.0](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)
[![NixOS unstable](https://img.shields.io/badge/NixOS-unstable-5277C3.svg?logo=nixos&logoColor=white)](https://nixos.org)

Run the [immurok](https://github.com/immurok) fingerprint key on NixOS.

The immurok is a small Bluetooth fingerprint reader. With its Linux app
([immurok/app-linux-rs](https://github.com/immurok/app-linux-rs)) you can
approve `sudo`, polkit prompts and SSH with a touch instead of typing a
password. Upstream ships .deb, .rpm and Arch packages, and the app expects to
edit `/etc/pam.d` and `~/.ssh/config` itself, which doesn't work on NixOS. This
flake packages the app and sets everything up declaratively instead, as a
NixOS module and a home-manager module.

This is a community project, not an official immurok one. If the app itself
misbehaves, report it [upstream](https://github.com/immurok/app-linux-rs/issues).
If something on the Nix side is broken, [open an issue here](https://github.com/jbSdev/immurok-nix/issues).

## What you get

Turn on `services.immurok.enable` and you have:

- `sudo` and polkit prompts that accept a touch. Your password still works
  whenever the key is off, out of range, or the daemon isn't running.
- An SSH agent on `/run/immurok/agent.sock` that signs with keys stored on the
  device.

And a few optional extras:

- Touch to unlock hyprlock.
- A Claude Code skill, plus an optional hook, so the agent has to show you a
  command before it runs `sudo`, SSH, or reads a secret.
- The quick-fill picker from `immurok-gui` (copies to the clipboard).

One thing it won't do unless you ask: let a fingerprint replace your login
password. Login and display-manager PAM services (greetd, gdm, sddm and so on)
are refused unless you set `services.immurok.pam.allowLoginServices`, so after
a reboot the password is still the only way in.

## What you need

- An immurok and a Bluetooth adapter that works with BlueZ.
- NixOS on x86_64 or aarch64. I test against `nixos-unstable`; stable releases
  probably work but CI doesn't cover them.
- home-manager if you want the user-side bits (SSH hosts, hyprlock, Claude
  Code, quick-fill). The NixOS module works fine without it.

## Installing

Add the flake to your inputs. GitHub is the main home and Codeberg has a
mirror, so use whichever you prefer:

```nix
inputs.immurok-nix = {
  url = "github:jbSdev/immurok-nix";
  # url = "github:jbSdev/immurok-nix/v0.1.0";              # pin a release
  # url = "git+https://codeberg.org/jbSdev/immurok-nix";   # Codeberg mirror
  inputs.nixpkgs.follows = "nixpkgs";
  inputs.home-manager.follows = "home-manager"; # only the tests use it
};
```

The package builds against your own nixpkgs. If you just want the package, it's
at `packages.<system>.immurok`, and `overlays.default` adds it as `pkgs.immurok`.

On the NixOS side:

```nix
{ inputs, ... }: {
  imports = [ inputs.immurok-nix.nixosModules.default ];
  services.immurok = {
    enable = true;               # daemon, sudo + polkit, SSH agent
    screenUnlock.enable = true;  # only if you want touch-to-unlock
  };
}
```

And in home-manager (as a NixOS module or standalone):

```nix
{ inputs, ... }: {
  imports = [ inputs.immurok-nix.homeModules.default ];
  programs.immurok = {
    enable = true;
    sshAgent.hosts = [ "github.com" ];   # default is "*"
    hyprlock = { enable = true; idleLockMinutes = 10; };
    claudeCode.enable = true;
  };
}
```

If you already use gpg-agent or ssh-agent for SSH, narrow `sshAgent.hosts` to
the hosts that should use the key on the device and leave the rest alone.

Two things worth knowing:

- Lock your screen with `loginctl lock-session`, not by running `hyprlock`
  directly. The daemon only unlocks a session that logind knows is locked, and
  going through hypridle is what tells logind.
- The approval dialogs come from a user service tied to
  `graphical-session.target`. Hyprland and Sway under home-manager, and most
  desktop environments, start that target for you. If the dialogs never show
  up, start the service from your compositor config with
  `systemctl --user start immurok-session-agent`.

### Without flakes

The modules don't depend on the flake, so you can import them from a pinned
checkout (npins, niv, plain `fetchTarball`):

```nix
let
  immurok-nix = fetchTarball "https://github.com/jbSdev/immurok-nix/archive/v0.1.0.tar.gz";
in {
  imports = [ "${immurok-nix}/modules/nixos.nix" ];
  # home-manager: imports = [ "${immurok-nix}/modules/home-manager.nix" ];
}
```

## Setting up the device

After switching to the new configuration:

1. Pair the key with BlueZ: run `bluetoothctl`, then `scan on`,
   `pair <MAC>` and `trust <MAC>`.
2. Pair the app as your normal user, **not with sudo**: run `immurok-cli pair`
   and press the button on the device within 30 seconds. Whoever pairs first
   becomes the owner (recorded in `/var/lib/immurok/owner`), and only the
   owner's `sudo` accepts a touch.
3. Update the firmware from `immurok-gui` or `immurok-cli` before you rely on
   it.
4. Enroll your fingerprints, generate an SSH key on the device (P-256), and add
   its public key wherever you need it.
5. Try it out: `sudo true` (touch, then again with the key off to see the
   password prompt), `ssh -T git@github.com`, `loginctl lock-session` followed
   by a touch, and `imk run --agent -- sudo true`.

## Options

### `services.immurok` (NixOS)

| Option | Default | |
|---|---|---|
| `enable` | `false` | Daemon (system user `immurok`), session agent, D-Bus policy, Bluetooth. |
| `package` | `pkgs.immurok` | |
| `pam.enable` | `true` | `auth sufficient pam_immurok.so` before `pam_unix` in `pam.services`. |
| `pam.services` | `["sudo" "polkit-1"]` | Screen lockers can't use PAM (the daemon only answers root/polkitd). |
| `pam.timeout` | `30` | Seconds before falling back to the password. |
| `pam.allowLoginServices` | `false` | Allow `login`, `greetd`, `sddm`, `gdm-password`, … |
| `sshAgent.enable` | `true` | Serve `/run/immurok/agent.sock`. When off, the socket is moved somewhere only the daemon can reach. |
| `screenUnlock.enable` | `false` | Daemon may `loginctl unlock-session` (polkit rule). |
| `lockWithButton` | `false` | Device button locks the session. |
| `enforceSettings` | `true` | Rewrite the daemon's `settings.json` from these options on each start; `ssh_takeover` always off. |

### `programs.immurok` (home-manager)

| Option | Default | |
|---|---|---|
| `enable` | `false` | User tools (`immurok-cli`, `imk`, `immurok-gui`). |
| `package` | NixOS `services.immurok.package`, else `pkgs.immurok` | |
| `sshAgent.enable` | NixOS `sshAgent.enable` | `IdentityAgent /run/immurok/agent.sock` for `sshAgent.hosts`, ordered before `Host *`. |
| `sshAgent.hosts` | `["*"]` | |
| `sshAgent.setAuthSock` | `false` | Also export `SSH_AUTH_SOCK`. |
| `hyprlock.enable` | `false` | hypridle + `immurok-lock` (sets `LockedHint`, runs hyprlock). |
| `hyprlock.idleLockMinutes` | `null` | |
| `claudeCode.enable` | `false` | Installs the `using-imk` skill (via `programs.claude-code.skills` if enabled, else `~/.claude/skills`). |
| `claudeCode.enforce` | `false` | PreToolUse hook blocking unwrapped sudo/ssh/git-over-SSH. Needs `programs.claude-code.enable`, which makes home-manager own `~/.claude/settings.json`. |
| `quickFill.enable` | `false` | Background GUI service; bind a key to `immurok-gui --quick-fill`. |

## How this differs from upstream's packages

Most of the changes exist so the app doesn't fight a declarative system:

- PAM comes from your NixOS config. `immurok-pam-helper` is replaced by a stub
  that just exits, so the "install PAM" buttons in the GUI and CLI can't `sed`
  your `/etc/pam.d`.
- `ssh_takeover`, which rewrites `~/.ssh/config`, is always off. Use
  `programs.immurok.sshAgent` instead.
- The BLE helper and the approval dialog run on pinned Python interpreters
  rather than whatever `python3` is on `PATH`.
- The daemon logs at upstream's default level (warnings and errors), and
  requests that import keys or secrets are logged without their payload even
  if you turn the level up.
- The session agent starts with your graphical session instead of
  `default.target`, so it can see `WAYLAND_DISPLAY`.
- There's no XDG autostart entry for `immurok-gui`. Enable
  `programs.immurok.quickFill` if you want it running in the background.

## Security

The PAM rules are `sufficient` and sit right before `pam_unix`. A touch saves
you typing the password, but the password always still works, whether the key
is missing or the daemon is stopped. The `fallback` test checks both cases.

When `imk run --agent` gets approved, the first `sudo` by the owner in the next
10 seconds goes through without a second touch. That's how one approval covers
a wrapped `sudo` command.

Keep the device firmware up to date. If you find a security problem in this
packaging, please report it privately as described in [SECURITY.md](SECURITY.md).

## Encrypted disks

A LUKS root works as-is (there's a test for it). The daemon has nothing to do
before boot and keeps its state in `/var/lib/immurok`. Unlocking LUKS itself
with a fingerprint isn't supported, though: it would need BlueZ, Python and the
pairing key in the initrd, and the initrd lives on the unencrypted `/boot`.

## When something goes wrong

- Daemon logs: `systemctl status immurok-daemon`, `journalctl -u immurok-daemon`,
  or `/var/log/immurok/daemon.log`.
- No dialogs or notifications: check `systemctl --user status immurok-session-agent`.
- `sudo` never takes a touch and the log says `NOT_OWNER`: the device was paired
  by another user, often root via `sudo immurok-cli pair`. Stop the daemon,
  delete `/var/lib/immurok/owner`, start it again and pair as yourself.
- `sudo` asks for the password right after a touch: you ran two separate sudo
  calls, the window ran out, or the key disconnected.

## Hacking on it

```sh
nix build .#immurok
nix flake check -L      # package, formatting, home-manager eval, VM tests (needs KVM)
nix fmt
```

[CONTRIBUTING.md](CONTRIBUTING.md) has the rest. The firmware, the OTA tools
and upstream's own agent skill are BSL-1.1, so none of them are redistributed
here. `skills/using-imk/SKILL.md` was written separately for Linux.

## License

Apache-2.0, the same as the upstream Linux app.
