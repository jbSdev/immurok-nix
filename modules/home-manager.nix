{
  config,
  lib,
  pkgs,
  options,
  osConfig ? null,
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

  cfg = config.programs.immurok;

  agentSocket = "/run/immurok/agent.sock";

  hyprlockPackage =
    if config.programs.hyprlock.enable or false then
      config.programs.hyprlock.package
    else
      pkgs.hyprlock;

  # logind only flips LockedHint when the locker asks it to, and the daemon
  # unlocks the session only while LockedHint=yes. hyprlock does not set it,
  # so wrap it.
  immurokLock = pkgs.writeShellApplication {
    name = "immurok-lock";
    runtimeInputs = [ pkgs.systemd ];
    text = ''
      set_hint() {
        busctl call org.freedesktop.login1 /org/freedesktop/login1/session/auto \
          org.freedesktop.login1.Session SetLockedHint b "$1" || true
      }
      set_hint true
      trap 'set_hint false' EXIT
      ${lib.getExe hyprlockPackage} "$@"
    '';
  };

  # PreToolUse hook: refuse commands that need a touch unless they go through
  # `imk run --agent`, so the approval dialog explains the touch.
  enforceHook = pkgs.writeShellApplication {
    name = "immurok-claude-enforce";
    runtimeInputs = [
      pkgs.jq
      pkgs.gnugrep
    ];
    text = ''
      cmd=$(jq -r '.tool_input.command // empty')
      [ -n "$cmd" ] || exit 0
      case "$cmd" in
        "imk run --agent "*) exit 0 ;;
      esac
      # Only match in command position, so `git commit -m "fix git push"` passes.
      if printf '%s\n' "$cmd" | grep -Eq '(^|[;&|(]|\$\()[[:space:]]*((sudo|ssh|scp|sftp|rsync)([[:space:]]|$)|git([[:space:]]+-[^[:space:]]+([[:space:]]+[^-[:space:]][^[:space:]]*)?)*[[:space:]]+(push|pull|fetch|clone)([[:space:]]|$)|imk[[:space:]]+get[[:space:]])'; then
        echo "This command needs an immurok fingerprint touch. Re-run it as: imk run --agent -- <command> (see the using-imk skill)." >&2
        exit 2
      fi
    '';
  };

  hasClaudeSkills = options ? programs.claude-code.skills;
  useClaudeModule = hasClaudeSkills && (config.programs.claude-code.enable or false);
in
{
  options.programs.immurok = {
    enable = mkEnableOption "the immurok fingerprint key user tools";

    package = mkOption {
      type = types.package;
      default =
        if osConfig != null && osConfig.services.immurok.enable or false then
          osConfig.services.immurok.package
        else
          pkgs.immurok or (pkgs.callPackage ../pkgs/immurok { });
      defaultText = lib.literalExpression "osConfig.services.immurok.package or pkgs.immurok";
      description = "The immurok package to use.";
    };

    sshAgent = {
      enable = mkOption {
        type = types.bool;
        # Pointing SSH at a socket the daemon doesn't serve breaks agent auth.
        default = if osConfig != null then osConfig.services.immurok.sshAgent.enable or true else true;
        defaultText = lib.literalExpression "osConfig.services.immurok.sshAgent.enable or true";
        description = ''
          Use the fingerprint-gated agent (`${agentSocket}`) for the hosts in
          {option}`programs.immurok.sshAgent.hosts`.
        '';
      };

      hosts = mkOption {
        type = types.listOf types.str;
        default = [ "*" ];
        example = [ "github.com" ];
        description = ''
          SSH `Host` patterns that should use the immurok agent. Narrow this to
          keep another agent (gpg-agent, ssh-agent) for everything else.
        '';
      };

      setAuthSock = mkOption {
        type = types.bool;
        default = false;
        description = "Also export `SSH_AUTH_SOCK=${agentSocket}` in the session.";
      };
    };

    hyprlock = {
      enable = mkEnableOption ''
        touch-to-unlock for hyprlock. Runs hypridle with a lock command that
        sets logind's LockedHint, which the daemon needs to unlock the session.
        Lock with `loginctl lock-session`. Requires
        `services.immurok.screenUnlock.enable` on the NixOS side
      '';

      idleLockMinutes = mkOption {
        type = types.nullOr types.ints.positive;
        default = null;
        example = 10;
        description = "Lock after this many idle minutes. `null` disables idle locking.";
      };
    };

    claudeCode = {
      enable = mkEnableOption ''
        the using-imk skill for Claude Code, which teaches it to wrap sudo, SSH
        and secret reads in `imk run --agent` so each one needs your touch
      '';

      enforce = mkOption {
        type = types.bool;
        default = false;
        description = ''
          Add a PreToolUse hook that blocks unwrapped `sudo`, `ssh`, `scp`,
          `rsync`, `git push/pull/fetch/clone` and `imk get` commands.
          Requires `programs.claude-code.enable`, which makes home-manager
          own `~/.claude/settings.json`.
        '';
      };
    };

    quickFill.enable = mkEnableOption ''
      the background settings / quick-fill service. Bind a key to
      `immurok-gui --quick-fill` to open the picker
    '';
  };

  config = mkIf cfg.enable (mkMerge [
    {
      home.packages = [ cfg.package ];

      assertions = [
        {
          assertion = osConfig == null || osConfig.services.immurok.enable or false;
          message = "programs.immurok needs services.immurok.enable = true in the NixOS configuration.";
        }
        {
          assertion =
            !cfg.hyprlock.enable || osConfig == null || osConfig.services.immurok.screenUnlock.enable or false;
          message = "programs.immurok.hyprlock needs services.immurok.screenUnlock.enable = true in the NixOS configuration.";
        }
        {
          assertion = !cfg.claudeCode.enforce || useClaudeModule;
          message = "programs.immurok.claudeCode.enforce needs programs.claude-code.enable = true.";
        }
      ];
    }

    (mkIf cfg.sshAgent.enable {
      programs.ssh.enable = mkDefault true;
      # Ordered before "*" because ssh keeps the first value it sees.
      programs.ssh.settings = lib.genAttrs cfg.sshAgent.hosts (
        host:
        if host == "*" then
          { IdentityAgent = agentSocket; }
        else
          lib.hm.dag.entryBefore [ "*" ] { IdentityAgent = agentSocket; }
      );
      home.sessionVariables = mkIf cfg.sshAgent.setAuthSock { SSH_AUTH_SOCK = agentSocket; };
    })

    (mkIf cfg.hyprlock.enable {
      home.packages = [ immurokLock ];
      services.hypridle = {
        enable = true;
        settings = {
          general = {
            lock_cmd = mkDefault "pidof hyprlock || ${lib.getExe immurokLock}";
            # Sent by logind when the daemon unlocks the session.
            unlock_cmd = mkDefault "pkill -USR1 hyprlock";
            before_sleep_cmd = mkDefault "loginctl lock-session";
          };
          listener = lib.optional (cfg.hyprlock.idleLockMinutes != null) {
            timeout = cfg.hyprlock.idleLockMinutes * 60;
            on-timeout = "loginctl lock-session";
          };
        };
      };
    })

    (mkIf cfg.claudeCode.enable (mkMerge [
      (lib.optionalAttrs hasClaudeSkills {
        programs.claude-code.skills = mkIf useClaudeModule { using-imk = ../skills/using-imk/SKILL.md; };
      })
      (mkIf (!useClaudeModule) {
        home.file.".claude/skills/using-imk/SKILL.md".source = ../skills/using-imk/SKILL.md;
      })
      (lib.optionalAttrs hasClaudeSkills {
        programs.claude-code.settings = mkIf cfg.claudeCode.enforce {
          hooks.PreToolUse = [
            {
              matcher = "Bash";
              hooks = [
                {
                  type = "command";
                  command = lib.getExe enforceHook;
                }
              ];
            }
          ];
        };
      })
    ]))

    (mkIf cfg.quickFill.enable {
      systemd.user.services.immurok-gui = {
        Unit = {
          Description = "immurok settings and quick-fill";
          PartOf = [ "graphical-session.target" ];
          After = [ "graphical-session.target" ];
        };
        Service = {
          ExecStart = "${cfg.package}/bin/immurok-gui --gapplication-service";
          Restart = "on-failure";
        };
        Install.WantedBy = [ "graphical-session.target" ];
      };
    })
  ]);
}
