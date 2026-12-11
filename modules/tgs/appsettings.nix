# The Nix store is world readable, no secrets here. Secrets would go in the module's environmentFile
# (from agenix) as environment variables, e.g. Database__ConnectionString.
{
  globals,
  database,
  user,
}: {
  Database = {
    DatabaseType = "MariaDB";
    # Over the socket, MariaDB authenticates the tgstation-server system user (unix_socket), so
    # there is no password to keep out of the store.
    ConnectionString = "Server=/run/mysqld/mysqld.sock;Protocol=Unix;Database=${database};User ID=${user}";
    ResetAdminPassword = false;
  };
  General = {
    # Config version the TGS release expects (v6.19.2 release notes: Configuration 5.9.0)
    ConfigVersion = "5.9.0";
    ValidInstancePaths = [globals.tgs.instances-path];
    # Serves /metrics on its own port (all interfaces, only localhost scrapes it)
    PrometheusPort = globals.tgs.prometheus-port;
    # How long a graceful shutdown (SIGUSR1, what systemd stops TGS with) waits for the round to end
    # before stopping DreamDaemon. The default 300 minutes would hold up every stop and reboot.
    # 0 stops it at once. TGS then logs "Restart handlers error!" (a TaskCanceledException wrapped
    # in an AggregateException), which is harmless.
    ShutdownTimeoutMinutes = 0;
  };
  FileLogging.Disable = false;
  # Listens on all interfaces, the firewall only opens it on the VPN. Caddy serves it on the
  # internet through the tunnel (modules/tgs).
  Kestrel.Endpoints.Http.Url = "http://0.0.0.0:${toString globals.tgs.port}";
  ControlPanel = {
    Enable = true;
    AllowAnyOrigin = true;
  };
  # TGS raises live DreamDaemon processes to AboveNormal (needs CAP_SYS_NICE, which the module
  # grants) so the game stays ahead of other services on the host. TGS itself stays at normal
  # priority, and deployments run below it (LowPriorityDeploymentProcesses, on by default). Applied
  # when DreamDaemon launches.
  Session.HighPriorityLiveDreamDaemon = true;
  Security = {
    OAuth = {
      GitHub = {
        RedirectUrl = "https://${globals.tgs.domain}/app/";
        ClientId = globals.tgs.oauth.github.client-id;
        # ClientSecret is set by environment variable Security__OAuth__GitHub__ClientSecret
      };
    };
  };
}
