# agenix recipients: who can decrypt each secret. Not imported by the NixOS config.
# Edit a secret with `agenix -e <name>.age` from this directory.
let
  keys = import ../keys.nix;
in {
  # yescrypt hash for the Cockpit-only monitor user:
  #   mkpasswd -m yescrypt | tr -d '\n' | agenix -e monitor-password.age
  "monitor-password.age".publicKeys = keys.all-users ++ [keys.systems.vm];

  # restic repository password (modules/backup.nix). The backups can't be read without
  # it, so keep a copy outside this repository too (a password manager).
  #   openssl rand -base64 32 | tr -d '\n' | agenix -e restic-password.age
  "restic-password.age".publicKeys = keys.all-users ++ [keys.systems.vm];
}
