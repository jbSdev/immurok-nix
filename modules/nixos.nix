{
  config,
  lib,
  pkgs,
  ...
}:

let
  inherit (lib)
    mkEnableOption
    mkOption
    mkIf
    mkMerge
    mkDefault
    types
    ;

  cfg = config.services.immurok;

  # The PAM module, D-Bus policy and polkit rule all hard-code these.
  user = "immurok";
  runtimeDir = "/run/immurok";

  # Services where a fingerprint would replace the *first* password of a boot
  # or login. Refused unless pam.allowLoginServices is set.
  loginServices = [
    "login"
    "greetd"
    "sddm"
    "gdm-password"
    "lightdm"
    "ly"
    "cosmic-greeter"
  ];

  # Toggles the daemon reads from /var/lib/immurok/settings.json.
  daemonSettings = {
    unlock_sudo = cfg.pam.enable && lib.elem "sudo" cfg.pam.services;
    unlock_polkit = cfg.pam.enable && lib.elem "polkit-1" cfg.pam.services;
    unlock_screen = cfg.screenUnlock.enable;
    lock_screen = cfg.lockWithButton;
    # Rewrites ~/.ssh/config in place; never wanted on a declarative system.
    ssh_takeover = false;
  };

  seedSettings = pkgs.writeShellScript "immurok-seed-settings" ''
    set -eu
    f="$STATE_DIRECTORY/settings.json"
    [ -s "$f" ] || echo '{}' > "$f"
    ${lib.getExe pkgs.jq} --argjson d ${lib.escapeShellArg (builtins.toJSON daemonSettings)} \
      '. * $d' "$f" > "$f.tmp"
    chmod 0600 "$f.tmp"
    mv "$f.tmp" "$f"
  '';

  # With the SSH agent off, the daemon still binds its agent socket (it exits
  # if it cannot), so put it in a directory only the daemon can enter.
  hideAgentSocket = pkgs.writeShellScript "immurok-hide-agent" ''
    mkdir -p -m 0700 "$RUNTIME_DIRECTORY/disabled"
  '';
in
{
  options.services.immurok = {
    enable = mkEnableOption "the immurok fingerprint key daemon";

    package = mkOption {
      type = types.package;
      default = pkgs.immurok or (pkgs.callPackage ../pkgs/immurok { });
      defaultText = lib.literalExpression "pkgs.immurok";
      description = "The immurok package to use.";
    };

    pam = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = ''
          Accept a fingerprint touch in place of the password for the PAM
          services in {option}`services.immurok.pam.services`. The rule is
          `sufficient`, so the password still works when the key is absent.
        '';
      };

      services = mkOption {
        type = types.listOf types.str;
        default = [
          "sudo"
          "polkit-1"
        ];
        example = [
          "sudo"
          "polkit-1"
          "doas"
        ];
        description = ''
          PAM services that accept a fingerprint. The daemon only answers
          requests from root or polkitd, so services that run PAM as the
          unprivileged user (screen lockers) cannot use this path; see
          {option}`services.immurok.screenUnlock.enable` instead.
        '';
      };

      timeout = mkOption {
        type = types.ints.positive;
        default = 30;
        description = "Seconds to wait for a touch before falling back to the password.";
      };

      allowLoginServices = mkOption {
        type = types.bool;
        default = false;
        description = ''
          Allow login and display-manager services (${lib.concatStringsSep ", " loginServices})
          in {option}`services.immurok.pam.services`. Off by default so the
          password stays the only way in after boot — this matters most with
          an unencrypted disk, where the login password is the main barrier.
        '';
      };
    };

    sshAgent.enable = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Serve the fingerprint-gated SSH agent on `${runtimeDir}/agent.sock`.
        Keys are ECDSA P-256 and live on the device. Point SSH at the socket
        with the home-manager module or `IdentityAgent`.
      '';
    };

    screenUnlock.enable = mkEnableOption ''
      unlocking the graphical session with a touch. The daemon calls
      `loginctl unlock-session` when logind reports `LockedHint=yes`, so the
      locker must set that hint (the home-manager module's `hyprlock` addon
      does this for hyprlock)
    '';

    lockWithButton = mkEnableOption "locking the session with the device button";

    enforceSettings = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Write the toggles derived from these options into the daemon's
        settings.json on every start, so changes made in the GUI do not
        drift from the configuration. `ssh_takeover` is always forced off.
      '';
    };
  };

  config = mkIf cfg.enable (mkMerge [
    {
      assertions = [
        {
          assertion =
            cfg.pam.allowLoginServices
            || !cfg.pam.enable
            || lib.intersectLists loginServices cfg.pam.services == [ ];
          message = ''
            services.immurok.pam.services contains a login service
            (${lib.concatStringsSep ", " (lib.intersectLists loginServices cfg.pam.services)}).
            Set services.immurok.pam.allowLoginServices = true if you really want a
            fingerprint to replace the login password.
          '';
        }
      ];

      hardware.bluetooth.enable = mkDefault true;

      users.users.${user} = {
        isSystemUser = true;
        group = user;
        description = "immurok fingerprint daemon";
      };
      users.groups.${user} = { };

      environment.systemPackages = [ cfg.package ];
      services.dbus.packages = [ cfg.package ];

      systemd.services.immurok-daemon = {
        description = "immurok BLE fingerprint authentication daemon";
        wantedBy = [ "multi-user.target" ];
        wants = [ "bluetooth.target" ];
        after = [
          "bluetooth.target"
          "dbus.service"
        ];
        # No RUST_LOG: keep upstream's default level (warnings and errors).
        # Upstream's --debug logs every BLE frame, key material included.
        environment = lib.optionalAttrs (!cfg.sshAgent.enable) {
          IMMUROK_AGENT_SOCKET = "${runtimeDir}/disabled/agent.sock";
        };
        serviceConfig = {
          Type = "simple";
          ExecStartPre =
            lib.optional cfg.enforceSettings seedSettings
            ++ lib.optional (!cfg.sshAgent.enable) hideAgentSocket;
          ExecStart = "${cfg.package}/bin/immurok-daemon";
          User = user;
          Group = user;
          RuntimeDirectory = "immurok";
          RuntimeDirectoryMode = "0755";
          RuntimeDirectoryPreserve = "yes";
          StateDirectory = "immurok";
          StateDirectoryMode = "0700";
          LogsDirectory = "immurok";
          LogsDirectoryMode = "0750";
          Restart = "on-failure";
          RestartSec = 5;

          # Same sandbox as the upstream unit.
          NoNewPrivileges = true;
          ProtectHome = true;
          ProtectSystem = "strict";
          PrivateTmp = true;
          ProtectControlGroups = true;
          ProtectKernelModules = true;
          ProtectKernelTunables = true;
          RestrictNamespaces = true;
          RestrictRealtime = true;
          RestrictSUIDSGID = true;
          LockPersonality = true;
          RestrictAddressFamilies = [
            "AF_UNIX"
            "AF_NETLINK"
          ];
        };
      };

      # Dialogs (sudo / agent approval) and notifications in the user's
      # session. Bound to the graphical session so WAYLAND_DISPLAY is set.
      systemd.user.services.immurok-session-agent = {
        description = "immurok session agent (approval dialogs, notifications)";
        wantedBy = [ "graphical-session.target" ];
        partOf = [ "graphical-session.target" ];
        after = [ "graphical-session.target" ];
        serviceConfig = {
          ExecStart = "${cfg.package}/bin/immurok-session-agent";
          Restart = "always";
          RestartSec = 2;
        };
      };
    }

    (mkIf cfg.pam.enable {
      security.pam.services = lib.genAttrs cfg.pam.services (name: {
        rules.auth.immurok = {
          control = "sufficient";
          modulePath = "${cfg.package}/lib/security/pam_immurok.so";
          order = config.security.pam.services.${name}.rules.auth.unix.order - 10;
          args = [ "timeout=${toString cfg.pam.timeout}" ];
        };
      });
    })

    (mkIf (cfg.screenUnlock.enable || cfg.lockWithButton) {
      security.polkit.enable = true;
      security.polkit.extraConfig = ''
        // immurok: let the daemon lock/unlock the active session. Lock() and
        // Unlock() share this action id.
        polkit.addRule(function(action, subject) {
          if (subject.user == "${user}" &&
              action.id == "org.freedesktop.login1.lock-sessions") {
            return polkit.Result.YES;
          }
        });
      '';
    })
  ]);
}
