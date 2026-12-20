{
  config,
  pkgs,
  globals,
  ...
}: {
  imports = [./backup/options.nix];

  # Each service declares its own database and user next to it (ensureDatabases, ensureUsers).
  services.mysql = {
    enable = true;
    package = pkgs.mariadb;
    settings.mysqld = {
      bind-address = "0.0.0.0";
      port = globals.mariadb.port;
      # CREATE TABLE ... DATA DIRECTORY would let any user with CREATE have mysqld write files
      # outside its data directory (its RuntimeDirectory in RAM). Nothing here uses it.
      symbolic-links = false;
    };
    # mysql_install_db leaves anonymous users with no password and a test database every user may
    # write to (nixpkgs runs it without --skip-test-db), so any local process could log in and fill
    # the pool. Removed as mariadb-secure-installation does, when the data directory is created.
    initialScript = pkgs.writeText "mysql-remove-defaults.sql" ''
      DELETE FROM mysql.global_priv WHERE User = ''';
      DROP DATABASE IF EXISTS test;
      DELETE FROM mysql.db WHERE Db = 'test' OR Db = 'test\\_%';
      FLUSH PRIVILEGES;
    '';
  };

  environment.persistence.${globals.persist.system}.directories = [
    (with config.services.mysql; {
      directory = dataDir;
      inherit user group;
      mode = "0700";
    })
  ];
  # The dumps cover it (backup/mysql.nix)
  psychonaut.backup.skip = ["${globals.persist.system}${config.services.mysql.dataDir}"];

  services.prometheus.exporters.process.settings.process_names = [
    {
      name = "MariaDB";
      comm = ["mysqld" "mariadbd"];
    }
  ];

  networking.firewall.interfaces.${globals.vpn.interface}.allowedTCPPorts = [globals.mariadb.port];
}
