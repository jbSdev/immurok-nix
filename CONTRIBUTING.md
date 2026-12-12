# Contributing

Issues and pull requests are welcome. For anything security-sensitive, see
[SECURITY.md](SECURITY.md) first.

## Checks

```sh
nix fmt                 # format (nixfmt)
nix flake check -L      # package, formatting, home-manager eval, VM tests
```

The VM tests (`base`, `fallback`, `luks`) need KVM. Without it, build the
rest on its own:

```sh
nix build -L .#checks.x86_64-linux.{package,formatting,home-manager}
```

## Changes to the modules

- Add or extend a test in `tests/` for new behaviour. PAM, socket and
  permission changes need a VM test.
- Update the option tables in `README.md`.
- Add an entry under `Unreleased` in `CHANGELOG.md`.

## Updating the package

```sh
nix run nixpkgs#nix-update -- --flake immurok
nix build -L .#immurok
```

`nix-update` bumps the version, the source hash and `cargoHash`. If a
`substituteInPlace --replace-fail` in `postPatch` no longer matches, check
whether upstream fixed the problem (drop the patch) or moved the code (update
it), then run the full `nix flake check`.
