#!/usr/bin/env bash

# Replaces a host's random secrets (secrets/<host>/) with new random values.
#
#   scripts/rotate-secrets.sh <host> [name...]
#
# Without names, all of them the host has: api-key, api-dev-key, api-exposed-key,
# grafana-admin-password, mediawiki-admin-password, game-db-password. Needs agenix (the flake's dev shell)
# and openssl. The old values stay in git history, encrypted. Nothing is deployed, the
# script prints what is left to do.
#
# Not rotated here, since a new file alone would break something:
#   restic-password      each repository (local, B2) keeps its own copy of the
#                        key. Change it in all of them on the host first (restic key
#                        passwd), or the next backup fails
#   grafana-secret-key   encrypts the keys to what Grafana keeps in its database, a new
#                        one leaves them unreadable
#   monitor-password     a password you choose and type into Cockpit
#   bot-token, website-env, grafana-discord-webhook, cloudflared, cloudflare-api-token
#                        issued by Discord and Cloudflare, rotated there
#   tgs-oauth-github, tgs-github-pat
#                        a GitHub OAuth app's client secret and a personal access token,
#                        made again on GitHub
#   b2-env               a B2 application key, made again with backblaze-b2 key create
#   attic-env            signs attic's tokens, a new one invalidates every token
#   game-comms, game-word-filter, game-secret
#                        the game's config files, from the old server and the codebase,
#                        edited with agenix -e
set -euo pipefail

all=(api-key api-dev-key api-exposed-key grafana-admin-password mediawiki-admin-password game-db-password)

# Prints a new value for a secret, without a trailing newline
generate() {
  case "$1" in
    api-key | api-dev-key | api-exposed-key | game-db-password) openssl rand -hex 32 | tr -d '\n' ;;
    grafana-admin-password | mediawiki-admin-password) openssl rand -base64 24 | tr -d '\n' ;;
  esac
}

if [[ $# -lt 1 ]]; then
  echo "Usage: $0 <host> [name...]" >&2
  exit 1
fi
host=$1
shift
secrets_dir="$(cd "$(dirname "$0")/../secrets" && pwd)"
if [[ ! -d "$secrets_dir/$host" ]]; then
  echo "No secrets for host '$host' in $secrets_dir." >&2
  exit 1
fi

names=("$@")
if [[ ${#names[@]} -eq 0 ]]; then
  # A host without a service has no file for it
  for name in "${all[@]}"; do
    if [[ -e "$secrets_dir/$host/$name.age" ]]; then
      names+=("$name")
    fi
  done
fi
for name in "${names[@]}"; do
  if [[ " ${all[*]} " != *" $name "* ]]; then
    echo "$name: not rotated by this script, see its header for why." >&2
    exit 1
  fi
done

echo "Rotating $host's: ${names[*]}"
read -r -p "The new values replace the current ones. Continue? [y/N] " answer
if [[ $answer != [yY] ]]; then
  exit 1
fi

# agenix finds its rules from the working directory. With piped input it encrypts
# without decrypting the old file first.
cd "$secrets_dir"
for name in "${names[@]}"; do
  generate "$name" | agenix -e "$host/$name.age"
  echo "Rotated $host/$name.age"
done

rotated() { [[ " ${names[*]} " == *" $1 "* ]]; }

echo
echo "Next: deploy (colmena apply --on $host switch)."
if rotated api-key || rotated api-dev-key || rotated api-exposed-key; then
  echo "- The API, the bot and the website restart with the new keys on the deploy."
fi
if rotated api-dev-key || rotated api-exposed-key; then
  echo "- Whoever calls the API with the dev or exposed key needs the new one:"
  echo "    cd secrets && agenix -d $host/api-dev-key.age    # or api-exposed-key.age"
fi
if rotated api-exposed-key; then
  cat <<'EOF'
- Where the game sends the exposed key too (APITOKEN in its secret-entries, celeste), it
  takes the new one at the end of the round, when its config is written. Until then the API refuses the game's calls, so
  deploy between rounds or end the round.
EOF
fi
if rotated grafana-admin-password; then
  cat <<'EOF'
- Grafana reads its admin password only when it creates its database. After the
  deploy, on the host:
    CONF=$(tr '\0' '\n' < /proc/$(pgrep -x grafana)/cmdline | grep config.ini)
    sudo cat /run/agenix/grafana-admin-password | \
      sudo -u grafana grafana cli --homepath /var/lib/grafana --config "$CONF" \
      admin reset-admin-password --password-from-stdin
EOF
fi
if rotated game-db-password; then
  cat <<'EOF'
- The game's MariaDB user gets the new password on the deploy, the game itself at the
  end of the round (its config is written then, read when the next round starts). Until
  then the game's new database connections fail, so deploy between rounds or end the round.
EOF
fi
if rotated mediawiki-admin-password; then
  cat <<'EOF'
- MediaWiki reads the admin password only when it installs the wiki. After the
  deploy, on the host:
    mediawiki-changePassword --user=admin --password="$(sudo cat /run/agenix/mediawiki-admin-password)"
EOF
fi
