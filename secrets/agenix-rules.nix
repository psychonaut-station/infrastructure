# agenix recipients: who can decrypt each secret. globals.nix imports it too and builds each host's
# globals.secrets from its rules, so keep it plain Nix that evaluates anywhere. Each host has its
# own copies in secrets/<host>/, readable by the owner's keys and that host only, so a test host
# never holds production's secrets.
# From this directory: `agenix -e <host>/<name>.age`.
let
  keys = import ../keys.nix;

  # Every host's secrets
  common = [
    # yescrypt hash for the Cockpit-only monitor user:
    #   mkpasswd -m yescrypt | tr -d '\n' | agenix -e <host>/monitor-password.age
    "monitor-password"

    # restic repository password (modules/backup). The backups can't be read without
    # it, so keep a copy outside this repository too (a password manager).
    #   openssl rand -base64 32 | tr -d '\n' | agenix -e <host>/restic-password.age
    "restic-password"

    # The off-site restic repository in Backblaze B2 (modules/backup/b2.nix), an env file:
    #   RESTIC_REPOSITORY=s3:https://s3.<region>.backblazeb2.com/<bucket>
    #   AWS_ACCESS_KEY_ID=<keyID>
    #   AWS_SECRET_ACCESS_KEY=<applicationKey>
    # The key is the host's own, limited to its bucket and without deleteFiles.
    #   agenix -e <host>/b2-env.age
    "b2-env"

    # Grafana's admin password (modules/monitoring). Grafana reads it only when it
    # creates its database, later changes need `grafana cli admin reset-admin-password`.
    #   openssl rand -base64 24 | tr -d '\n' | agenix -e <host>/grafana-admin-password.age
    "grafana-admin-password"

    # Grafana's secret_key, encrypts the secrets it keeps in its database
    #   openssl rand -hex 32 | tr -d '\n' | agenix -e <host>/grafana-secret-key.age
    "grafana-secret-key"

    # The Discord webhook URL Grafana sends alerts to (modules/monitoring/grafana/alerting.nix)
    #   agenix -e <host>/grafana-discord-webhook.age
    "grafana-discord-webhook"

    # The website's secrets (modules/psychonaut/website), an env file of KEY=value
    # lines: NEXTAUTH_SECRET, AUTH_DISCORD_ID, AUTH_DISCORD_SECRET, VERIFY_WEBHOOK_URL.
    # API_KEY comes from api-key.age.
    #   agenix -e <host>/website-env.age
    "website-env"

    # The Discord bot's token (modules/psychonaut/bot), a bare value. The API uses it too.
    #   agenix -e <host>/bot-token.age
    "bot-token"

    # The API's keys (modules/psychonaut/api), each a bare value. api-key is the
    # X-API-KEY the bot and the website send, the other two open only some routes
    # (X-DEV-KEY, X-EXP-KEY). Never empty, an empty header would match an empty key.
    #   openssl rand -hex 32 | tr -d '\n' | agenix -e <host>/api-dev-key.age
    "api-key"
    "api-dev-key"
    "api-exposed-key"

    # MediaWiki's "admin" password (modules/wiki), a bare value. Read only
    # when the wiki is installed into an empty database, later: mediawiki-changePassword.
    #   openssl rand -base64 24 | tr -d '\n' | agenix -e <host>/mediawiki-admin-password.age
    "mediawiki-admin-password"

    # The Cloudflare tunnel's credentials (modules/cloudflared.nix, set in hosts/<host>),
    # the JSON that `cloudflared tunnel create <tunnel-name>` writes
    "cloudflared"

    # The game's config files the server-config repository leaves out (its .gitignore;
    # modules/psychonaut/server-config, set per instance in hosts/<host>), each the file
    # as the game reads it.
    #   agenix -e <host>/game-comms.age < comms.txt
    "game-comms"
    "game-word-filter"

    # The password of the game's MariaDB user (database.password in
    # psychonaut.tgs.instances, modules/tgs), a bare value.
    #   openssl rand -hex 32 | tr -d '\n' | agenix -e <host>/game-db-password.age
    "game-db-password"

    # The secret of TGS's GitHub OAuth app (modules/tgs, its client ID is in globals.tgs.oauth),
    # a bare value. preStart puts it in TGS's appsettings.
    #   printf %s '<secret>' | agenix -e <host>/tgs-oauth-github.age
    "tgs-oauth-github"

    # A GitHub personal access token TGS's GitHub API calls use instead of the anonymous rate
    # limit (modules/tgs), a bare value like the one above. It needs no access to any repository.
    #   printf %s '<token>' | agenix -e <host>/tgs-github-pat.age
    "tgs-github-pat"

    # attic's environment file, with the key its tokens are signed with.
    # A new one invalidates every token.
    #   printf 'ATTIC_SERVER_TOKEN_RS256_SECRET_BASE64=%s\n' "$(openssl genrsa -traditional 4096 | base64 -w0)" | agenix -e <host>/attic-env.age
    "attic-env"

    # The game's log archive's B2 keys (modules/psychonaut/game-logs/archive.nix has their rights),
    # each with the bucket:
    #   RCLONE_CONFIG_B2_ACCOUNT=<keyID>
    #   RCLONE_CONFIG_B2_KEY=<applicationKey>
    #   RCLONE_CONFIG_ARCHIVE_REMOTE=b2:<bucket>
    "game-logs-b2-writer-env"
    "game-logs-b2-reader-env"
  ];

  celeste = [
    # A Cloudflare API token (modules/cloudflare-dns) the host keeps its DNS records with, a bare
    # value. Made from the "Edit zone DNS" template with only Zone, DNS, Edit, limited to the zone
    # (globals.cloudflare.zone). It can still change any record in the zone, so a test host
    # doesn't get one.
    #   agenix -e <host>/cloudflare-api-token.age
    "cloudflare-api-token"

    # The game's secret_config.txt (like the three above), which config.txt includes last.
    "game-secret"
  ];

  hosts = {
    celeste = common ++ celeste;
    mina = common;
  };

  rules = host:
    map (name: {
      name = "${host}/${name}.age";
      value.publicKeys = map (user: user.age) keys.all-users ++ [keys.hosts.${host}.age];
    });
in
  # One attribute per file, every host's in one set, as the agenix CLI reads it:
  #   {
  #     "mina/monitor-password.age".publicKeys = [keys.users.sefa.age keys.hosts.mina.age];
  #     "celeste/monitor-password.age".publicKeys = [keys.users.sefa.age keys.hosts.celeste.age];
  #     ...
  #   }
  builtins.listToAttrs (builtins.concatLists (builtins.attrValues (builtins.mapAttrs rules hosts)))
