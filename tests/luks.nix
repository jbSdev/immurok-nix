# Same module on an encrypted root (adapted from nixpkgs'
# systemd-initrd-luks-keyfile test): the daemon keeps no pre-boot state and
# the login path stays password-only.
{ self, pkgs, ... }:
let
  keyfile = pkgs.writeText "luks-keyfile" ''
    MIGHAoGBAJ4rGTSo/ldyjQypd0kuS7k2OSsmQYzMH6TNj3nQ/vIUjDn7fqa3slt2
    gV6EK3TmTbGc4tzC1v4SWx2m+2Bjdtn4Fs4wiBwn1lbRdC6i5ZYCqasTWIntWn+6
    FllUkMD5oqjOR/YcboxG8Z3B5sJuvTP9llsF+gnuveWih9dpbBr7AgEC
  '';
in
pkgs.testers.runNixOSTest {
  name = "immurok-luks";

  nodes.machine =
    { lib, pkgs, ... }:
    {
      imports = [ self.nixosModules.default ];
      services.immurok.enable = true;

      virtualisation = {
        emptyDiskImages = [ 512 ];
        useBootLoader = true;
        mountHostNixStore = true;
        useEFIBoot = true;
      };
      boot.loader.systemd-boot.enable = true;
      boot.initrd.systemd.enable = true;
      environment.systemPackages = [ pkgs.cryptsetup ];

      specialisation.boot-luks.configuration = {
        boot.initrd.luks.devices = lib.mkVMOverride {
          cryptroot = {
            device = "/dev/vdb";
            keyFile = "/etc/cryptroot.key";
          };
        };
        virtualisation.rootDevice = "/dev/mapper/cryptroot";
        boot.initrd.secrets."/etc/cryptroot.key" = keyfile;
      };
    };

  testScript =
    { nodes, ... }:
    let
      boot-luks = nodes.machine.specialisation.boot-luks.configuration.system.build.toplevel;
    in
    ''
      machine.wait_for_unit("multi-user.target")
      machine.succeed("cryptsetup luksFormat -q --iter-time=1 -d ${keyfile} /dev/vdb")
      machine.succeed("cryptsetup luksOpen --key-file ${keyfile} /dev/vdb cryptroot")
      machine.succeed("mkfs.ext4 /dev/mapper/cryptroot")

      machine.succeed("${boot-luks}/bin/switch-to-configuration boot")
      machine.succeed("sync")
      machine.crash()

      machine.wait_for_unit("multi-user.target")
      assert "/dev/mapper/cryptroot on / type ext4" in machine.succeed("mount")

      # Fresh encrypted root: state dir is created on first start.
      machine.wait_for_unit("immurok-daemon.service")
      machine.wait_until_succeeds("test -S /run/immurok/pam.sock")
      machine.succeed("test -f /var/lib/immurok/settings.json")
      machine.fail("grep -r pam_immurok /etc/pam.d/login")
    '';
}
