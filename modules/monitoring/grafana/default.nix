# Grafana, reached over the VPN. Reads Prometheus (../prometheus.nix) on localhost.
{
  config,
  pkgs,
  globals,
  ...
}: let
  prometheus = config.services.prometheus;
  user = config.systemd.services.grafana.serviceConfig.User;
  inherit (config.users.users.${user}) group;
  inherit (config.services.grafana) dataDir;
in {
  imports = [./alerting.nix ../../backup/options.nix];

  # NixOS fixes the user's UID but not the group's GID, which owns the persisted data dir
  users.groups.grafana.gid = config.ids.uids.grafana;

  age.secrets.grafana-admin-password = {
    file = globals.secrets.grafana-admin-password;
    owner = user;
  };
  age.secrets.grafana-secret-key = {
    file = globals.secrets.grafana-secret-key;
    owner = user;
  };

  services.grafana = {
    enable = true;
    settings = {
      server = {
        http_addr = "0.0.0.0";
        http_port = globals.grafana.port;
        domain = globals.vpn.address;
        enable_gzip = true;
      };
      # Read-only for everyone on the VPN, without logging in. Grafana can't declare users, and the
      # VPN is the access boundary anyway.
      "auth.anonymous" = {
        enabled = true;
        org_role = "Viewer";
      };
      # No login in the web UI, so nothing can be changed there. Admin work goes through this repo,
      # the HTTP API (basic auth) or `grafana cli` on the host.
      auth.disable_login_form = true;
      # Viewers may use Explore (ad-hoc queries) and edit panels in the browser, but not save them.
      users.viewers_can_edit = true;
      security = {
        # The admin is still reachable over the API, so it needs a real password.
        # Only read when Grafana creates its database on first start. Changing the secret later does
        # nothing. Reset it with `grafana cli admin reset-admin-password`.
        admin_password = "$__file{${config.age.secrets.grafana-admin-password.path}}";
        # Encrypts secrets Grafana stores in its database. The module has no default.
        secret_key = "$__file{${config.age.secrets.grafana-secret-key.path}}";
      };
    };
    provision = {
      enable = true;
      datasources.settings.datasources = [
        {
          name = "Prometheus";
          type = "prometheus";
          # Referenced by lib/dashboards.nix and lib/alert-rules.nix
          uid = "prometheus";
          url = "http://127.0.0.1:${toString prometheus.port}";
          isDefault = true;
          # Grafana assumes 15s otherwise and sizes $__rate_interval too small for our interval,
          # leaving gaps in rate() graphs.
          jsonData.timeInterval = prometheus.globalConfig.scrape_interval;
        }
      ];
      # Read from the store, edits made in the UI are not kept. To keep one, export the dashboard's
      # JSON into dashboards/.
      dashboards.settings.providers = [
        {
          name = "repo";
          options.path = pkgs.callPackage ./dashboards {};
        }
      ];
    };
  };

  environment.persistence.${globals.persist.system}.directories = [
    {
      directory = dataDir;
      inherit user group;
      mode = "0700";
    }
  ];
  # Not backed up because everything but the alert state and silences comes from this repo
  psychonaut.backup.skip = ["${globals.persist.system}${dataDir}"];

  networking.firewall.interfaces.${globals.vpn.interface}.allowedTCPPorts = [globals.grafana.port];
}
