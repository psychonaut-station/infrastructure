# The API (github.com/psychonaut-station/api, Rust/Rocket), built here from the flake input
# psychonaut-api and run as a host service on localhost behind Caddy.
{
  config,
  lib,
  pkgs,
  inputs,
  globals,
  ...
}: let
  inherit (globals.api) domain port database;
  user = "psychonaut-api";
  package = pkgs.callPackage ./package.nix {src = inputs.psychonaut-api;};

  schema = let
    file = "${inputs.psychonaut-api}/database_schema.sql";
  in
    lib.throwIfNot (builtins.pathExists file) "psychonaut-api has no database_schema.sql" file;

  toml = pkgs.formats.toml {};
  config-template = toml.generate "api-config.toml" (import ./config.nix {
    inherit lib globals user;
    inherit (config.psychonaut) tgs;
  });
  # Placeholder in config.nix and the credential that replaces it
  secrets = {
    "@API_KEY@" = "api-key";
    "@DEV_KEY@" = "api-dev-key";
    "@EXPOSED_KEY@" = "api-exposed-key";
    "@DISCORD_TOKEN@" = "bot-token";
  };
in {
  imports = [../../caddy.nix ./instances.nix];

  age.secrets = lib.genAttrs (lib.attrValues secrets) (name: {
    file = globals.secrets.${name};
  });

  users.users.${user} = {
    isSystemUser = true;
    group = user;
  };
  users.groups.${user} = {};

  systemd.services.psychonaut-api = {
    description = "Psychonaut API";
    wantedBy = ["multi-user.target"];
    after = ["mysql.service"];
    # It reads config.toml from its working directory
    preStart = ''
      for name in ${lib.concatStringsSep " " (lib.attrValues secrets)}; do
        if [ -z "$(tr -d '[:space:]' < "$CREDENTIALS_DIRECTORY/$name")" ]; then
          echo "$name is empty" >&2
          exit 1
        fi
      done
      install -m 0600 ${config-template} config.toml
      ${lib.concatStrings (lib.mapAttrsToList (placeholder: name: ''
          ${pkgs.replace-secret}/bin/replace-secret ${placeholder} "$CREDENTIALS_DIRECTORY/${name}" config.toml
        '')
        secrets)}
    '';
    # A new key leaves the unit unchanged (same /run/agenix paths)
    restartTriggers = map (name: config.age.secrets.${name}.file) (lib.attrValues secrets);
    serviceConfig = import ../../../lib/hardening.nix {
      ExecStart = lib.getExe package;
      User = user;
      Group = user;
      RuntimeDirectory = "psychonaut-api";
      WorkingDirectory = "/run/psychonaut-api";
      # agenix's files are root's, systemd hands the service a copy
      LoadCredential = lib.mapAttrsToList (_: name: "${name}:${config.age.secrets.${name}.path}") secrets;
      Restart = "on-failure";
      # Discord and the game over localhost, MariaDB over a unix socket
      IPAddressDeny = globals.private-ranges;
    };
  };

  # unix_socket authentication lets in the system user of the same name only. In every
  # instance's database it writes only to the tables its package names (psychonaut-api-grants
  # below), so a compromised API can't lift bans or make itself a game admin.
  services.mysql = {
    ensureDatabases = [database];
    ensureUsers = [
      {
        name = user;
        ensurePermissions =
          # CREATE and DROP for the schema, the rest for the API itself
          {"${database}.*" = "SELECT, INSERT, UPDATE, CREATE, DROP";}
          // lib.genAttrs (map (db: "${db}.*") config.psychonaut.tgs.databases) (_: "SELECT");
      }
    ];
  };

  # ensureDatabases creates the database empty. A fresh install gets the schema from the API's
  # source; a restored dump or migrated data already has tables and is left alone. The schema starts
  # with DROP TABLE, so never on a database with tables.
  systemd.services.psychonaut-api-schema = {
    description = "Psychonaut API database schema";
    wantedBy = ["psychonaut-api.service"];
    before = ["psychonaut-api.service"];
    # ensureDatabases runs in MariaDB's postStart
    requires = ["mysql.service"];
    after = ["mysql.service"];
    path = [config.services.mysql.package];
    serviceConfig = import ../../../lib/hardening.nix {
      Type = "oneshot";
      RemainAfterExit = true;
      User = user;
      Group = user;
      # MariaDB's socket only
      IPAddressDeny = "any";
    };
    # The source comes from another repository, so not as MariaDB's root
    script = ''
      tables=$(mariadb -N -B -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = '${database}'")
      if [ "$tables" -eq 0 ]; then
        echo "Empty database ${database}, loading the schema"
        mariadb ${database} < ${schema}
      fi
    '';
  };

  # A grant on a table fails while the table doesn't exist, and a game database is empty until
  # its schema is loaded by hand, so this runs on every start of the API and skips a missing one.
  # It takes back the table grants the package no longer names (ensurePermissions never revokes),
  # and changes a listed one only when its privileges differ.
  systemd.services.psychonaut-api-grants = lib.mkIf (config.psychonaut.tgs.databases != []) {
    description = "Psychonaut API's grants on the games' tables";
    wantedBy = ["psychonaut-api.service"];
    before = ["psychonaut-api.service"];
    # ensureUsers runs in MariaDB's postStart
    requires = ["mysql.service"];
    after = ["mysql.service"];
    path = [config.services.mysql.package];
    serviceConfig.Type = "oneshot";
    script = let
      account = "'${user}'@'localhost'";
      # As MariaDB lists a table's privileges in mysql.tables_priv, to compare with what is granted
      normalize = privileges: lib.concatStringsSep "," (lib.sort lib.lessThan (map (p: lib.toLower (lib.trim p)) (lib.splitString "," privileges)));
    in
      # A failed query fails the unit, instead of reading as a missing table
      "set -o pipefail\n"
      + lib.concatMapStrings (db: let
        query = sql: "mariadb -N -B -e \"${sql}\"";
        privileges-of = table: query "SELECT LOWER(Table_priv) FROM mysql.tables_priv WHERE User = '${user}' AND Host = 'localhost' AND Db = '${db}' AND Table_name = '${table}'";
      in ''
        granted=$(${query "SELECT Table_name FROM mysql.tables_priv WHERE User = '${user}' AND Host = 'localhost' AND Db = '${db}'"})
        for table in $granted; do
          case " ${lib.concatStringsSep " " (lib.attrNames package.gameTableGrants)} " in
            *" $table "*) ;;
            *) mariadb -e "REVOKE ALL PRIVILEGES ON \`${db}\`.\`$table\` FROM ${account}" ;;
          esac
        done
        ${lib.concatStrings (lib.mapAttrsToList (table: privileges: ''
            if [ -n "$(${query "SELECT 1 FROM information_schema.tables WHERE table_schema = '${db}' AND table_name = '${table}'"})" ]; then
              current=$(${privileges-of table} | tr ',' '\n' | sort | paste -sd,)
              if [ "$current" != "${normalize privileges}" ]; then
                # only when they differ, so a deploy doesn't take the API's rights away for a moment
                [ -n "$current" ] && mariadb -e "REVOKE ALL PRIVILEGES ON \`${db}\`.\`${table}\` FROM ${account}"
                mariadb -e "GRANT ${privileges} ON \`${db}\`.\`${table}\` TO ${account}"
              fi
            else echo "${db} has no ${table} yet, restart psychonaut-api after loading its schema"; fi
          '')
          package.gameTableGrants)}
      '')
      config.psychonaut.tgs.databases;
  };

  psychonaut.http.sites.${domain} = {
    upstream = "127.0.0.1:${toString port}";
    try-duration = "10s";
    log-format = ''
      format filter {
        # Caddy hides only Cookie and Authorization, not the API's key headers
        request>headers>X-Api-Key delete
        request>headers>X-Dev-Key delete
        request>headers>X-Exp-Key delete
      }
    '';
  };

  services.prometheus.exporters.process.settings.process_names = [
    {
      name = "api";
      comm = ["psychonaut-api"];
    }
  ];
}
