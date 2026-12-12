# Daemon comes up without Bluetooth hardware; PAM wiring is where we expect.
{ self, pkgs, ... }:
pkgs.testers.runNixOSTest {
  name = "immurok-base";

  nodes.machine = {
    imports = [ self.nixosModules.default ];
    services.immurok.enable = true;
  };

  nodes.noagent = {
    imports = [ self.nixosModules.default ];
    services.immurok = {
      enable = true;
      sshAgent.enable = false;
    };
  };

  testScript = ''
    machine.wait_for_unit("multi-user.target")
    machine.wait_for_unit("immurok-daemon.service")
    machine.wait_until_succeeds("test -S /run/immurok/pam.sock")
    machine.wait_until_succeeds("test -S /run/immurok/agent.sock")

    # The PAM module refuses to talk to a socket dir that is writable by others.
    machine.succeed("test \"$(stat -c '%a %U' /run/immurok)\" = '755 immurok'")
    machine.succeed("test \"$(stat -c '%a %U' /var/lib/immurok)\" = '700 immurok'")

    # Settings are seeded from the module, with ssh_takeover forced off.
    machine.succeed("${pkgs.jq}/bin/jq -e '.ssh_takeover == false and .unlock_sudo == true and .unlock_screen == false' /var/lib/immurok/settings.json")

    # pam_immurok comes before pam_unix in sudo and polkit-1, and nowhere near login.
    for svc in ["sudo", "polkit-1"]:
        out = machine.succeed(f"grep -n -e pam_immurok -e pam_unix.so /etc/pam.d/{svc} | grep '^[0-9]*:auth'")
        lines = out.strip().splitlines()
        assert "pam_immurok" in lines[0], f"{svc}: immurok is not the first auth rule:\n{out}"
        assert "sufficient" in lines[0], f"{svc}: immurok rule is not sufficient:\n{out}"
    machine.fail("grep pam_immurok /etc/pam.d/login")

    # The declarative stub replaces the /etc/pam.d editing helper.
    machine.fail("immurok-pam-helper add sudo")

    # A regular user may ask for status but not authenticate over the socket.
    machine.succeed("useradd -m bob")
    out = machine.succeed("su bob -c \"printf 'AUTH:bob:sudo' | ${pkgs.socat}/bin/socat -t2 - UNIX-CONNECT:/run/immurok/pam.sock\"")
    assert out.startswith("DENY"), f"unprivileged AUTH was not denied: {out!r}"

    # With the agent off, its socket sits in a dir only the daemon user can enter.
    noagent.wait_for_unit("immurok-daemon.service")
    noagent.wait_until_succeeds("test -S /run/immurok/disabled/agent.sock")
    noagent.succeed("test ! -e /run/immurok/agent.sock")
    noagent.succeed("useradd -m bob")
    noagent.fail("su bob -c \"${pkgs.socat}/bin/socat -t2 - UNIX-CONNECT:/run/immurok/disabled/agent.sock </dev/null\"")
  '';
}
