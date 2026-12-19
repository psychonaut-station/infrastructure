# A host's disk layout (systems/<host>/disko.nix) with modules/impermanence.nix. disko formats
# the disks as at install, and the system is installed and booted from them. Checks that / is
# rolled back on boot while /persist and its bind mounts are kept, and on a layout with more than
# one disk that the host boots with its first disk blank.
# disko's makeDiskoTest, not a nixosTest module like the other tests.
{
  pkgs,
  specialArgs,
  host,
}: let
  inherit (pkgs) lib;
  inherit (specialArgs) inputs;
  globals = import ../../globals.nix host;
  inherit (globals.persist) system;

  layout = import ../../systems/${host}/disko.nix {inherit globals;};
  disks = lib.attrValues layout.disko.devices.disk;
  # The firmware is UEFI where a disk has an ESP, else BIOS
  efi = lib.any (disk: lib.any (part: part.type or "" == "EF00") (lib.attrValues disk.content.partitions)) disks;
  hostId = "8425e349";

  # The installed system, only the layout and impermanence with the host's globals
  installed = inputs.nixpkgs.lib.nixosSystem {
    specialArgs = specialArgs // {inherit globals;};
    modules = [
      inputs.disko.nixosModules.disko
      ../../systems/${host}/disko.nix
      ../../modules/impermanence.nix
      ({config, ...}: {
        nixpkgs.pkgs = pkgs;
        networking.hostId = hostId;
        documentation.enable = false;
        system.stateVersion = config.system.nixos.release;
      })
    ];
  };
in
  inputs.disko.lib.testLib.makeDiskoTest {
    inherit pkgs efi;
    name = host;
    disko-config = {
      inherit (layout) disko;
      networking.hostId = hostId;
    };
    inherit (installed) extendModules;
    # disko's 4 GiB disks don't hold mina's 4 GiB swap and a pool
    extraInstallerConfig.virtualisation.emptyDiskImages = lib.mkForce (map (_: 8192) disks);
    # disko sets GRUB's devices for the test's disks, which mirroredBoots refuses (it installs to
    # each of its own)
    extraSystemConfig = lib.optionalAttrs (builtins.length (layout.boot.loader.grub.mirroredBoots or []) > 1) {
      boot.loader.grub.devices = lib.mkForce [];
    };
    extraTestScript = ''
      with subtest("the first boot keeps what it writes under ${system}"):
          machine.succeed("zfs list -H -t snapshot zroot/root@blank")
          machine.wait_for_unit("systemd-machine-id-commit.service")
          machine_id = machine.succeed("cat /etc/machine-id").strip()
          machine.succeed("touch /root-canary /var/log/persist-canary")
          machine.succeed("test -e ${system}/var/log/persist-canary")

      machine.shutdown()
      machine.start()
      machine.wait_for_unit("multi-user.target")

      with subtest("a boot rolls / back and keeps ${system}"):
          machine.fail("test -e /root-canary")
          machine.succeed("test -e /var/log/persist-canary")
          assert machine.succeed("cat /etc/machine-id").strip() == machine_id
          machine.succeed("journalctl -q -b UNIT=rollback-root.service JOB_TYPE=start JOB_RESULT=done | grep .")
          machine.fail("journalctl -q -b | grep -F 'rollback-root: rollback failed'")

      ${lib.optionalString (builtins.length disks > 1) ''
        import subprocess

        with subtest("with its first disk wiped, the host boots from the second disk's ESP and imports the pool degraded"):
            machine.shutdown()
            installer = next(m for m in driver.machines_qemu if m.name == "machine")
            subprocess.run(
                ["${pkgs.qemu-utils}/bin/qemu-img", "create", "-f", "qcow2", f"{installer.state_dir}/empty0.qcow2", "8G"],
                check=True,
            )
            machine.start()
            machine.wait_for_unit("multi-user.target")
            machine.succeed("test -e /var/log/persist-canary")
            machine.succeed("zpool status zroot | grep -F DEGRADED")
      ''}
    '';
  }
