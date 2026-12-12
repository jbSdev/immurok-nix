# The password must keep working when the key is absent, and quickly: with the
# daemon running but no device, and with the daemon stopped.
{ self, pkgs, ... }:
pkgs.testers.runNixOSTest {
  name = "immurok-fallback";

  nodes.machine = {
    imports = [ self.nixosModules.default ];
    services.immurok.enable = true;
    users.users.alice = {
      isNormalUser = true;
      extraGroups = [ "wheel" ];
      password = "foobar";
    };
  };

  testScript = ''
    import time

    def sudo_with_password():
        start = time.monotonic()
        machine.succeed("su - alice -c 'echo foobar | sudo -S -k true'")
        took = time.monotonic() - start
        assert took < 10, f"password fallback took {took:.1f}s"

    machine.wait_for_unit("multi-user.target")
    machine.wait_until_succeeds("test -S /run/immurok/pam.sock")

    with subtest("daemon up, no device"):
        sudo_with_password()
        machine.fail("su - alice -c 'echo wrong | sudo -S -k true'")

    with subtest("daemon stopped"):
        machine.succeed("systemctl stop immurok-daemon")
        sudo_with_password()
  '';
}
