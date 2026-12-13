#!/usr/bin/env bash

# Copies a host's restic repository (modules/backup/local.nix) to this machine over the VPN.
#
#   scripts/pull-backup.sh <host> [destination]
#
# The host's VPN address and repository path come from globals.nix. The destination
# defaults to ~/backups/psychonaut-<host>/restic.
#
# Files are only added, never deleted here: restic never changes a file once written,
# so the local copy stays a valid repository that also keeps the snapshots the host
# has since pruned. It grows over time; to trim it, run `restic forget --prune` on it.
# Don't pull around 06:00 UTC, when the host writes to the repository.
#
# The first pull needs the host's VPN address in ~/.ssh/known_hosts, with the host key
# from keys.nix:
#   echo "<vpn address> $(nix eval --raw --file keys.nix systems.<host>.ssh)" >> ~/.ssh/known_hosts
set -euo pipefail

if [[ $# -lt 1 || $# -gt 2 ]]; then
  echo "Usage: $0 <host> [destination]" >&2
  exit 1
fi
name=$1
root="$(cd "$(dirname "$0")/.." && pwd)"
# Also keeps the name safe to put into the Nix expression below
if [[ ! $name =~ ^[a-z0-9-]+$ || ! -d "$root/systems/$name" ]]; then
  echo "No host '$name' in $root/systems." >&2
  exit 1
fi

# Not `read < <(nix ...)`: a failed eval there would go unnoticed
values=$(
  nix --extra-experimental-features nix-command eval --raw --file "$root/globals.nix" \
    --apply "g: let x = g \"$name\"; in \"\${x.vpn.address} \${x.backup.repo}\""
)
read -r address repo <<<"$values"
host="deploy@$address"
dest="${2:-$HOME/backups/psychonaut-$name/restic}"

# A reinstalled host starts a new repository, with another id and key. Pulled over the
# old copy, its config would replace the old one and no old snapshot could be read again.
if [[ -f "$dest/config" ]]; then
  remote_id=$(ssh "$host" sudo sha256sum "$repo/config" | cut -d' ' -f1)
  local_id=$(sha256sum "$dest/config" | cut -d' ' -f1)
  if [[ "$remote_id" != "$local_id" ]]; then
    echo "$dest holds another repository than $host:$repo." >&2
    echo "Move it aside (e.g. to $dest-old) or pull into another destination." >&2
    exit 1
  fi
fi

echo "Pulling $host:$repo into $dest"
mkdir -p "$dest"
# The repository is root-only on the host; deploy has passwordless sudo.
# Lock files only matter to a running restic on the host.
rsync -a --info=stats1,progress2 \
  --exclude=/locks/ \
  --rsync-path="sudo rsync" \
  "$host:$repo/" "$dest/"
