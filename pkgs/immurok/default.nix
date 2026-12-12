{
  lib,
  rustPlatform,
  fetchFromGitHub,
  pkg-config,
  glib,
  wrapGAppsHook4,
  makeWrapper,
  gobject-introspection,
  dbus,
  gtk4,
  libadwaita,
  linux-pam,
  python3,
  systemd,
  libnotify,
  runtimeShell,
  nix-update-script,
}:

let
  # Runtime for ble-notify-helper.py, spawned by the daemon for all GATT I/O.
  helperPython = python3.withPackages (ps: [ ps.dbus-fast ]);
  # Runtime for the GTK4/libadwaita approval dialog.
  dialogPython = python3.withPackages (ps: [ ps.pygobject3 ]);
in
rustPlatform.buildRustPackage (finalAttrs: {
  pname = "immurok";
  version = "0.9.4";

  src = fetchFromGitHub {
    owner = "immurok";
    repo = "app-linux-rs";
    tag = "v${finalAttrs.version}";
    hash = "sha256-DyPXYTilZvw3XYPZTerdHP2q3uWNXGm2MAXv5BkotNg=";
  };

  cargoHash = "sha256-iohheKYsPlw+LuZVz+900Adbr22RM4/Yqtn6K2d3oSA=";

  postPatch = ''
    # The daemon runs the BLE helper as bare `python3`, which on NixOS has no
    # dbus-fast. Pin an interpreter that does.
    substituteInPlace crates/immurok-daemon/src/ble.rs \
      --replace-fail 'Command::new("python3")' 'Command::new("${helperPython}/bin/python3")'

    # Log KEY:IMPORT / KEY:OTP_IMPORT / KEY:API_IMPORT requests by their
    # command head only, never their payload.
    substituteInPlace crates/immurok-daemon/src/socket.rs \
      --replace-fail 'info!("Socket request: {}", line);' \
        'info!("Socket request: {}", if line.contains("_IMPORT:") || line.starts_with("KEY:IMPORT:") { format!("{}:<redacted>", line.splitn(3, ":").take(2).collect::<Vec<_>>().join(":")) } else { line.to_string() });'

    substituteInPlace scripts/immurok-auth-dialog \
      --replace-fail '#!/usr/bin/python3' '#!${dialogPython}/bin/python3'
  '';

  nativeBuildInputs = [
    pkg-config
    glib # glib-compile-resources for immurok-gui/build.rs
    wrapGAppsHook4
    gobject-introspection
    makeWrapper
  ];

  buildInputs = [
    dbus
    gtk4
    libadwaita
    linux-pam
  ];

  cargoBuildFlags = [ "--workspace" ];
  cargoTestFlags = [ "--workspace" ];
  checkFlags = [
    # Both assume PID 1 belongs to another user; in the build sandbox it is ours.
    "--skip=tty::tests::pid_1_is_not_mine"
    "--skip=tty::tests::renderer_ignores_pids_that_are_not_ours"
  ];

  postBuild = ''
    make -C pam CC=$CC
  '';

  postCheck = ''
    make -C pam test CC=$CC
  '';

  # We wrap the GTK programs ourselves so the daemon does not get a GTK env.
  dontWrapGApps = true;

  postInstall = ''
    install -Dm755 pam/pam_immurok.so $out/lib/security/pam_immurok.so

    install -Dm644 scripts/ble-notify-helper.py $out/libexec/immurok/ble-notify-helper.py
    install -Dm755 scripts/immurok-auth-dialog $out/libexec/immurok/immurok-auth-dialog

    # PAM is configured declaratively on NixOS; the upstream helper edits
    # /etc/pam.d with sed, which would fight the generated files.
    cat > $out/bin/immurok-pam-helper <<'EOF'
    #!${runtimeShell}
    echo "immurok-pam-helper: PAM is managed declaratively (services.immurok.pam in your NixOS config)." >&2
    exit 1
    EOF
    chmod +x $out/bin/immurok-pam-helper

    install -Dm644 packaging/dbus/immurok.conf $out/share/dbus-1/system.d/immurok.conf
    install -Dm644 packaging/com.immurok.Settings.service $out/share/dbus-1/services/com.immurok.Settings.service
    substituteInPlace $out/share/dbus-1/services/com.immurok.Settings.service \
      --replace-fail /usr/bin/immurok-gui $out/bin/immurok-gui
    install -Dm644 packaging/com.immurok.Settings.desktop $out/share/applications/com.immurok.Settings.desktop
    substituteInPlace $out/share/applications/com.immurok.Settings.desktop \
      --replace-fail 'Exec=immurok-gui' "Exec=$out/bin/immurok-gui"

    for d in packaging/icons/hicolor/*/apps; do
      size=$(basename "$(dirname "$d")")
      install -Dm644 "$d/com.immurok.Settings.png" \
        "$out/share/icons/hicolor/$size/apps/com.immurok.Settings.png"
    done
  '';

  postFixup = ''
    wrapGApp $out/bin/immurok-gui
    wrapGApp $out/libexec/immurok/immurok-auth-dialog

    wrapProgram $out/bin/immurok-daemon \
      --set-default IMMUROK_HELPER_DIR $out/libexec/immurok \
      --prefix PATH : ${lib.makeBinPath [ systemd ]}

    # The session agent looks for the dialog next to its own binary first.
    ln -s $out/libexec/immurok/immurok-auth-dialog $out/bin/immurok-auth-dialog
    wrapProgram $out/bin/immurok-session-agent \
      --prefix PATH : ${lib.makeBinPath [ libnotify ]}
  '';

  passthru.updateScript = nix-update-script { };

  meta = {
    description = "Linux companion app for the immurok BLE fingerprint key (daemon, PAM module, SSH agent, CLI, GUI)";
    homepage = "https://github.com/immurok/app-linux-rs";
    changelog = "https://github.com/immurok/app-linux-rs/blob/${finalAttrs.src.tag}/CHANGELOG.md";
    license = lib.licenses.asl20;
    platforms = lib.platforms.linux;
    mainProgram = "immurok-cli";
  };
})
