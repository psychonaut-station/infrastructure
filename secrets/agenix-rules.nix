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

  # Grafana's admin password (modules/monitoring). Grafana reads it only when it creates
  # its database, later changes need `grafana cli admin reset-admin-password`.
  #   openssl rand -base64 24 | tr -d '\n' | agenix -e grafana-admin-password.age
  "grafana-admin-password.age".publicKeys = keys.all-users ++ [keys.systems.vm];

  # Grafana's secret_key, encrypts the secrets it keeps in its database
  #   openssl rand -hex 32 | tr -d '\n' | agenix -e grafana-secret-key.age
  "grafana-secret-key.age".publicKeys = keys.all-users ++ [keys.systems.vm];

  # The Discord webhook URL Grafana sends alerts to (modules/monitoring/grafana/alerting.nix).
  #   agenix -e grafana-discord-webhook.age
  "grafana-discord-webhook.age".publicKeys = keys.all-users ++ [keys.systems.vm];

  # The website's secrets (modules/psychonaut/website.nix), an env file of KEY=value lines:
  # NEXTAUTH_SECRET, AUTH_DISCORD_ID, AUTH_DISCORD_SECRET, VERIFY_WEBHOOK_URL. API_KEY comes
  # from api-key.age.
  #   agenix -e website-env.age
  "website-env.age".publicKeys = keys.all-users ++ [keys.systems.vm];

  # The Discord bot's token (modules/psychonaut/bot), a bare value. The API uses it too.
  # vm runs a separate test bot, never the production one.
  #   agenix -e bot-token.age
  "bot-token.age".publicKeys = keys.all-users ++ [keys.systems.vm];

  # The API's keys (modules/psychonaut/api), each a bare value. api-key is the
  # X-API-KEY the bot and the website send, the other two open only some routes
  # (X-DEV-KEY, X-EXP-KEY). Never empty, an empty header would match an empty key.
  #   openssl rand -hex 32 | tr -d '\n' | agenix -e api-dev-key.age
  "api-key.age".publicKeys = keys.all-users ++ [keys.systems.vm];
  "api-dev-key.age".publicKeys = keys.all-users ++ [keys.systems.vm];
  "api-exposed-key.age".publicKeys = keys.all-users ++ [keys.systems.vm];

  # MediaWiki's "admin" password (modules/psychonaut/wiki), a bare value. Read only when
  # the wiki is installed into an empty database, later: mediawiki-changePassword.
  #   openssl rand -base64 24 | tr -d '\n' | agenix -e mediawiki-admin-password.age
  "mediawiki-admin-password.age".publicKeys = keys.all-users ++ [keys.systems.vm];

  # vm's Cloudflare tunnel credentials (modules/cloudflared.nix), the JSON that
  # `cloudflared tunnel create` writes
  "cloudflared-vm.age".publicKeys = keys.all-users ++ [keys.systems.vm];
}
