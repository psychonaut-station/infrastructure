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

  # unix_socket authentication lets in the system user of the same name only. It writes
  # to the games' discord_links, a grant on one table fails while the table doesn't exist.
  services.mysql = {
    ensureDatabases = [database];
    ensureUsers = [
      {
        name = user;
        # Its own database and every instance's
        ensurePermissions = lib.genAttrs (map (db: "${db}.*") ([database] ++ config.psychonaut.tgs.databases)) (_: "SELECT, INSERT, UPDATE");
      }
    ];
  };

  systemd.services.psychonaut-api = {
    description = "Psychonaut API";
    wantedBy = ["multi-user.target"];
    after = ["mysql.service"];
    # It reads config.toml from its working directory
    preStart = ''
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

  services.caddy.virtualHosts."http://${domain}" = {
    extraConfig = ''
      reverse_proxy 127.0.0.1:${toString port} {
        # Deploys restart the API, hold requests until it is back
        lb_try_duration 10s
      }
    '';
    logFormat = ''
      output file ${config.services.caddy.logDir}/access-${domain}.log
      format filter {
        # Caddy hides only Cookie and Authorization, not the API's key headers
        request>headers>X-Api-Key delete
        request>headers>X-Dev-Key delete
        request>headers>X-Exp-Key delete
      }
    '';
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
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    # As root, MariaDB's admin over the socket
    script = ''
      tables=$(mariadb -N -B -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = '${database}'")
      if [ "$tables" -eq 0 ]; then
        echo "Empty database ${database}, loading the schema"
        mariadb ${database} < ${schema}
      fi
    '';
  };

  services.prometheus.exporters.process.settings.process_names = [
    {
      name = "api";
      comm = ["psychonaut-api"];
    }
  ];
}
