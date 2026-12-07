# VM tests: each boots NixOS VMs with some of our modules and checks what they do. They take
# minutes and need KVM, so they are not in `nix flake check`. Each test is tests/<name>.nix,
# a nixosTest module. Its nodes get the specialArgs the hosts get (flake.nix).
{
  pkgs,
  specialArgs,
  sharedModules,
}: let
  inherit (pkgs) lib;
  inherit (specialArgs) inputs;
  vm = import ../globals.nix "vm";

  # An age identity made for the tests, every secret is encrypted to it.
  # In the store, so readable by anyone (test values only).
  identity = pkgs.runCommand "test-age-identity" {nativeBuildInputs = [pkgs.age];} "age-keygen -o $out 2>/dev/null";
  # Each holds test-<name>
  secret = name: _:
    pkgs.runCommand "${name}.age" {
      nativeBuildInputs = [pkgs.age];
      value = "test-${name}";
    } ''printf %s "$value" | age -e -i ${identity} -o $out'';

  # nixpkgs' WireGuard keys for tests, the VPN's client is peer0
  wireguard-keys = import "${pkgs.path}/nixos/tests/wireguard/snakeoil-keys.nix";

  # vm's values, with the test secrets and a VPN client whose private key the tests know
  globals =
    vm
    // {
      secrets = lib.mapAttrs secret vm.secrets;
      vpn =
        vm.vpn
        // {
          peers = [
            {
              name = "client";
              address = "10.248.0.2";
              public-key = wireguard-keys.peer0.publicKey;
            }
          ];
        };
    };

  # See: https://nixos.org/manual/nixos/unstable/#sec-writing-nixos-tests
  test = name:
    pkgs.testers.runNixOSTest {
      imports = [./${name}.nix];
      _module.args = {inherit globals wireguard-keys;};
      # The hosts' specialArgs, with the tests' globals
      node.specialArgs = specialArgs // {inherit globals;};
      defaults = {
        imports =
          sharedModules
          ++ [
            # The option our modules persist with. / is not rolled back in the tests,
            # there is no ZFS (modules/impermanence.nix), persist.root is a plain directory.
            inputs.impermanence.nixosModules.impermanence
          ];
        # impermanence warns when /var/lib/nixos (the users' UIDs) isn't persisted, which our
        # impermanence.nix does on the hosts. UIDs change only on a reboot, no test reboots.
        environment.persistence.${globals.persist.system}.enableWarnings = false;
        age.identityPaths = ["${identity}"];
      };
    };

  # Every tests/<name>.nix but this file
  names = map (lib.removeSuffix ".nix") (lib.attrNames (lib.filterAttrs
    (file: type: type == "regular" && lib.hasSuffix ".nix" file && file != "default.nix")
    (builtins.readDir ./.)));
in
  lib.genAttrs names test
