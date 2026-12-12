# Evaluate the NixOS + home-manager modules together with every addon on and
# check the generated user files.
{
  self,
  pkgs,
  home-manager,
  ...
}:
let
  system = import "${pkgs.path}/nixos/lib/eval-config.nix" {
    inherit (pkgs.stdenv.hostPlatform) system;
    modules = [
      self.nixosModules.default
      home-manager.nixosModules.home-manager
      {
        boot.loader.grub.enable = false;
        fileSystems."/".device = "/dev/null";
        system.stateVersion = "26.05";

        services.immurok = {
          enable = true;
          screenUnlock.enable = true;
        };
        programs.hyprlock.enable = true;

        users.users.alice.isNormalUser = true;
        home-manager.useGlobalPkgs = true;
        home-manager.users.alice = {
          imports = [ self.homeModules.default ];
          home.stateVersion = "26.05";
          programs.ssh.settings."*".IdentityAgent = "/run/user/1000/gnupg/S.gpg-agent.ssh";
          programs.hyprlock.enable = true;
          programs.claude-code.enable = true;
          programs.immurok = {
            enable = true;
            sshAgent.hosts = [ "github.com" ];
            hyprlock = {
              enable = true;
              idleLockMinutes = 10;
            };
            claudeCode = {
              enable = true;
              enforce = true;
            };
            quickFill.enable = true;
          };
        };
      }
    ];
  };
  hm = system.config.home-manager.users.alice;
  files = hm.home-files;
  sshConfig = hm.home.file.".ssh/config".source;
in
pkgs.runCommand "immurok-home-manager-check" { } ''
  set -eu
  # github.com uses the immurok agent and appears before the gpg "*" block.
  gh=$(grep -n '^Host github.com' ${sshConfig} | cut -d: -f1)
  star=$(grep -n '^Host \*' ${sshConfig} | cut -d: -f1)
  test "$gh" -lt "$star"
  sed -n "$gh,$((gh+2))p" ${sshConfig} | grep -q 'IdentityAgent /run/immurok/agent.sock'

  grep -q 'immurok-lock' ${files}/.config/hypr/hypridle.conf
  grep -q 'pkill -USR1 hyprlock' ${files}/.config/hypr/hypridle.conf
  grep -Eq 'timeout ?= ?600' ${files}/.config/hypr/hypridle.conf

  test -e ${files}/.claude/skills/using-imk/SKILL.md
  settings=${files}/.claude/settings.json
  ${pkgs.jq}/bin/jq -e '.hooks.PreToolUse[0].matcher == "Bash"' $settings

  # The enforce hook: exit 2 blocks the command, exit 0 lets it run.
  hook=$(${pkgs.jq}/bin/jq -r '.hooks.PreToolUse[0].hooks[0].command' $settings)
  run() { ${pkgs.jq}/bin/jq -n --arg c "$1" '{tool_input:{command:$c}}' | $hook 2>/dev/null; }
  for c in 'sudo nixos-rebuild switch' 'cd x && git push' 'git -C repo fetch' 'ls | ssh host cat' 'imk get imk://otp/aws'; do
    rc=0; run "$c" || rc=$?; test "$rc" = 2 || { echo "not blocked: $c"; exit 1; }
  done
  for c in 'imk run --agent -- sudo true' 'git commit -m "fix git push"' 'grep sudo README' 'ls -la'; do
    run "$c" || { echo "wrongly blocked: $c"; exit 1; }
  done

  touch $out
''
