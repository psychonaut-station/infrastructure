{
  config,
  pkgs,
  globals,
  ...
}: {
  services.mysql = {
    enable = true;
    package = pkgs.mariadb;
    # Listens on all interfaces so the desktop can reach it over the VPN, the firewall
    # limits access. Binding to wg0's address would make MariaDB depend on WireGuard being up.
    settings.mysqld.bind-address = "0.0.0.0";

    # These users authenticate with unix_socket, no password needed.
    # The desktop user is created by hand: 'sefa'@'10.x.x.%' IDENTIFIED BY '...'
    ensureDatabases = ["tgstation_server"];
    ensureUsers = [
      {
        name = "tgstation-server";
        ensurePermissions."tgstation_server.*" = "ALL PRIVILEGES";
      }
    ];
  };

  environment.persistence.${globals.persist.system}.directories = [
    (with config.services.mysql; {
      directory = dataDir;
      inherit user group;
      mode = "0700";
    })
  ];

  networking.firewall.interfaces.${globals.vpn.interface}.allowedTCPPorts = [globals.db.port];
}
