# The API (github.com/psychonaut-station/api, Rust/Rocket), built here from the flake
# input psychonaut-api and run as a host service on localhost behind Caddy.
{
  config,
  lib,
  pkgs,
  inputs,
  globals,
  ...
}: let
  inherit (globals.api) domain port database;
  user = "api";
  package = pkgs.callPackage ./package.nix {src = inputs.psychonaut-api;};
  config-template = (pkgs.formats.toml {}).generate "api-config.toml" (import ./config.nix {inherit lib globals user;});
  # Placeholder in config.nix and the credential that replaces it
  secrets = {
    "@API_KEY@" = "api-key";
    "@DEV_KEY@" = "api-dev-key";
    "@EXPOSED_KEY@" = "api-exposed-key";
    "@DISCORD_TOKEN@" = "bot-token";
  };
in {
  imports = [../../caddy.nix];

  age.secrets = lib.genAttrs (lib.attrValues secrets) (name: {
    file = ../../../secrets/${name}.age;
  });

  users.users.${user} = {
    isSystemUser = true;
    group = user;
  };
  users.groups.${user} = {};

  # The schema of its own database is created by hand. unix_socket authentication
  # lets in the system user of the same name only. It writes to the game's
  # discord_links, a grant on one table fails while the table doesn't exist.
  services.mysql = {
    ensureDatabases = [database];
    ensureUsers = [
      {
        name = user;
        ensurePermissions = {
          "${database}.*" = "ALL PRIVILEGES";
          "${globals.tgs.game-database}.*" = "SELECT, INSERT, UPDATE";
        };
      }
    ];
  };

  systemd.services.api = {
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
    serviceConfig = import ../../../lib/hardening.nix {
      ExecStart = lib.getExe package;
      User = user;
      Group = user;
      RuntimeDirectory = "api";
      WorkingDirectory = "/run/api";
      # agenix's files are root's, systemd hands the service a copy
      LoadCredential = lib.mapAttrsToList (_: name: "${name}:${config.age.secrets.${name}.path}") secrets;
      Restart = "on-failure";
      IPAddressDeny = [
        "10.0.0.0/8"
        "172.16.0.0/12"
        "192.168.0.0/16"
        "100.64.0.0/10"
        "fc00::/7"
        "link-local"
      ];
      IPAddressAllow = map (peer: peer.address) globals.vpn.peers;
    };
  };

  services.caddy.virtualHosts."http://${domain}".extraConfig = ''
    reverse_proxy 127.0.0.1:${toString port} {
      # Deploys restart the API, hold requests until it is back
      lb_try_duration 10s
    }
  '';

  # Program group for the process exporter (modules/monitoring), unused without it
  services.prometheus.exporters.process.settings.process_names = [
    {
      name = "api";
      comm = ["psychonaut-api"];
    }
  ];

  networking.firewall.interfaces.${globals.vpn.interface}.allowedTCPPorts = [port];
}
