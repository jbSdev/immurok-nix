# Security policy

## Scope

This repository covers the Nix packaging and the NixOS / home-manager modules:
the generated PAM rules, the polkit rule, the D-Bus policy, the daemon's
systemd unit and sandbox, socket and state-directory permissions, the patches
in `pkgs/immurok`, and the Claude Code hook.

Bugs in the immurok app itself (daemon, PAM module, CLI, GUI) or in the device
firmware belong upstream at
[immurok/app-linux-rs](https://github.com/immurok/app-linux-rs). If you are not
sure which side a problem is on, report it here privately and it will be
forwarded.

## Reporting a vulnerability

Please do not open a public issue. Use GitHub's
[private vulnerability reporting](https://github.com/jbSdev/immurok-nix/security/advisories/new)
and include the flake revision, your NixOS version and the relevant part of
your `services.immurok` / `programs.immurok` configuration.

You should get a reply within a week. Fixes are released as a new tag and
noted in [CHANGELOG.md](CHANGELOG.md).

## Supported versions

Only the latest release and `main` receive fixes.
