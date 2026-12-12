# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project
uses [Semantic Versioning](https://semver.org/).

## [Unreleased]

## [0.1.0] - 2026-12-11

First public release.

### Added

- `immurok` package (upstream app-linux-rs 0.9.4): daemon, PAM module, SSH
  agent, CLI (`immurok-cli`, `imk`), GUI and session agent.
- NixOS module `services.immurok`: daemon as a sandboxed system user, sudo and
  polkit through PAM with password fallback, SSH agent, screen unlock, device
  button lock, declarative daemon settings. Login and display-manager services
  are refused unless explicitly allowed.
- home-manager module `programs.immurok`: SSH agent per host, hyprlock
  touch-to-unlock through hypridle, Claude Code skill and enforcement hook,
  quick-fill service.
- Checks: package build, formatting, home-manager evaluation, and NixOS VM
  tests for the base setup, password fallback and a LUKS root.

[Unreleased]: https://github.com/jbSdev/immurok-nix/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/jbSdev/immurok-nix/releases/tag/v0.1.0
