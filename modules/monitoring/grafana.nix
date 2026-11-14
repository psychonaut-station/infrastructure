# Grafana, reached over the VPN. Reads Prometheus (prometheus.nix) on localhost.
{
  config,
  pkgs,
  globals,
  ...
}: let
  prometheus = config.services.prometheus;

  user = config.systemd.services.grafana.serviceConfig.User;
  inherit (config.users.users.${user}) group;

  dashboards = pkgs.linkFarm "grafana-dashboards" [
    {
      name = "node-exporter-full.json";
      # grafana.com/grafana/dashboards/1860. It picks the default Prometheus data source
      # on its own (a datasource variable, no import inputs), so it is served as is.
      path = pkgs.fetchurl {
        name = "node-exporter-full.json";
        url = "https://grafana.com/api/dashboards/1860/revisions/46/download";
        hash = "sha256-5Y3cXcU11MkB+U2pZIvD49Wue2946Y4YW86LKJlhzqM=";
      };
    }
    {
      name = "overview.json";
      path = pkgs.writeText "overview.json" (builtins.toJSON (import ./overview-dashboard.nix));
    }
  ];
in {
  age.secrets.grafana-admin-password = {
    file = ../../secrets/grafana-admin-password.age;
    owner = user;
  };
  age.secrets.grafana-secret-key = {
    file = ../../secrets/grafana-secret-key.age;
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
      # Read-only for everyone on the VPN, without logging in. Grafana can't declare
      # users, and the VPN is the access boundary anyway.
      "auth.anonymous" = {
        enabled = true;
        org_role = "Viewer";
      };
      # No login in the web UI, so nothing can be changed there. Admin work goes through
      # this repo, the HTTP API (basic auth) or `grafana cli` on the host.
      auth.disable_login_form = true;
      # Viewers may use Explore (ad-hoc queries) and edit panels in the browser, but not
      # save them.
      users.viewers_can_edit = true;
      security = {
        # The admin is still reachable over the API, so it needs a real password.
        # Only read when Grafana creates its database on first start. Changing the secret
        # later does nothing. Reset it with `grafana cli admin reset-admin-password`.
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
          # Referenced by overview-dashboard.nix
          uid = "prometheus";
          url = "http://127.0.0.1:${toString prometheus.port}";
          isDefault = true;
          # Grafana assumes 15s otherwise and sizes $__rate_interval too small for
          # our interval, leaving gaps in rate() graphs.
          jsonData.timeInterval = prometheus.globalConfig.scrape_interval;
        }
      ];
      # Read from the store, edits made in the UI are not kept. To keep one, export the
      # dashboard's JSON into this module.
      dashboards.settings.providers = [
        {
          name = "repo";
          options.path = dashboards;
        }
      ];
    };
  };

  # Its database is small and stays in the backup
  environment.persistence.${globals.persist.system}.directories = [
    {
      directory = config.services.grafana.dataDir;
      inherit user group;
      mode = "0700";
    }
  ];

  networking.firewall.interfaces.${globals.vpn.interface}.allowedTCPPorts = [globals.grafana.port];
}
