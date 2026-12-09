# The API's config.toml. The store is world readable, the keys are placeholders, default.nix fills
# them in from agenix when the service starts.
{
  lib,
  globals,
  user,
  tgs,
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
    game_database = tgs.main.database.name;
    api_database = globals.api.database;
  };
  # Game servers it reports: the instances with a title (fields from default.nix)
  servers =
    map (instance: {
      name = instance.title;
      address = "127.0.0.1:${toString instance.port}";
      connection_address = instance.connection-address;
      error_message = instance.error-message;
    })
    (builtins.filter (instance: instance.title != null) tgs.instances);
}
