# Public SSH keys, shared by users.nix (login) and secrets/agenix-rules.nix (agenix recipients).
rec {
  users = {
    sefa-desktop = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIC0+4r6afCKn+hea0x5BU4vliHoRT1LG8Gi+CgHgxPrH";
    # Used by colmena, nixos-anywhere and agenix
    sefa-wsl = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJ7eHLUpL80TOw4Iv2GVnw2i8pdp+ad2ORoHZ/wpI598";
  };

  # Host keys (/persist/ssh/ssh_host_ed25519_key.pub). A reinstall generates a new one
  # unless the old key is carried over; then update it here and rekey with `agenix -r`.
  systems = {
    vm = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBrFc7Ot4ihyZMZWr2TNhFeup+/HaRTcV2d0z77jrF2w";
  };

  all-users = builtins.attrValues users;
}
