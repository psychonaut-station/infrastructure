{
  config,
  pkgs,
  globals,
  ...
}: {
  imports = [./backup/options.nix];

  services.mysql = {
    enable = true;
    package = pkgs.mariadb;
    settings.mysqld = {
      bind-address = "0.0.0.0";
      port = globals.mariadb.port;
    };
    # Each service declares its own database and user next to it (ensureDatabases, ensureUsers).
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
