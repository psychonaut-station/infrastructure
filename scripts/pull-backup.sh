#!/usr/bin/env bash

# Copies a host's restic repository (modules/backup.nix) to this machine over the VPN.
#
#   scripts/pull-backup.sh [destination]
#
# Files are only added, never deleted here: restic never changes a file once written,
# so the local copy stays a valid repository that also keeps the snapshots the host
# has since pruned. It grows over time; to trim it, run `restic forget --prune` on it.
# Don't pull around 04:00 UTC, when the host writes to the repository.
#
# The first pull needs the host's VPN address in ~/.ssh/known_hosts, with the host key
# from keys.nix: echo "10.248.0.1 ssh-ed25519 AAAA..." >> ~/.ssh/known_hosts
set -euo pipefail

host="${BACKUP_HOST:-deploy@10.248.0.1}"
dest="${1:-$HOME/backups/psychonaut-vm/restic}"

mkdir -p "$dest"
# The repository is root-only on the host; deploy has passwordless sudo.
# Lock files only matter to a running restic on the host.
rsync -a --info=stats1,progress2 \
  --exclude=/locks/ \
  --rsync-path="sudo rsync" \
  "$host:/var/backup/restic/" "$dest/"
