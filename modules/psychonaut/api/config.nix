# The API's config.toml. The store is world readable, the keys are placeholders,
# default.nix fills them in from agenix when the service starts.
{
  lib,
  globals,
  user,
}: {
  address = "127.0.0.1"; # Caddy
  inherit (globals.api) port;
  secret = "@API_KEY@";
  dev_secret = "@DEV_KEY@";
  dev_routes = ["/v2/player"];
  exposed_secret = "@EXPOSED_KEY@";
  exposed_routes = ["/v2/patreon" "/v2/patreon/patrons" "/v2/discord/user" "/v2/discord/member"];
  cli_colors = false;
  log_level = "critical";
  discord = {
    token = "@DISCORD_TOKEN@";
    guild = lib.toInt globals.bot.guild-id;
    patreon_role = lib.toInt globals.api.patreon-role;
  };
  database = {
    inherit user;
    # unix_socket authentication, no password
    password = "";
    socket = "/run/mysqld/mysqld.sock";
    # Required, unused with the socket
    host = "127.0.0.1";
    port = globals.mariadb.port;
    # Reads one game's tables, the main instance's
    game_database = globals.tgs.main.database;
    api_database = globals.api.database;
  };
  servers =
    map ({
      name,
      local-port,
      local-address ? "127.0.0.1",
      public-port ? local-port,
      public-address,
      error-message ? "Rebooting",
    }: {
      inherit name;
      address = "${local-address}:${toString local-port}";
      connection_address = "${public-address}:${toString public-port}";
      error_message = error-message;
    })
    globals.api.servers;
}
