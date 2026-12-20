{
  config,
  lib,
  globals,
  ...
}: let
  inherit (globals.cockpit) port;
in {
  # Monitoring only. Closed to the outside, reached over the VPN.
  services.cockpit = {
    enable = true;
    inherit port;
    openFirewall = false;
    # Cockpit rejects the websocket from any other address the page was opened on.
    allowed-origins = ["https://${globals.vpn.address}:${toString port}"];
  };

  # On the VPN's address only, so the sandboxed services, which deny private ranges, can't reach it
  # over localhost. FreeBind, since systemd may open the socket before wg0 has the address.
  systemd.sockets.cockpit = {
    listenStreams = lib.mkForce ["" "${globals.vpn.address}:${toString port}"];
    socketConfig.FreeBind = true;
  };

  # The Cockpit login. Not in wheel, so it can watch but not administer: metrics and unit states are
  # world readable, systemd-journal grants every service's logs. No SSH keys and SSH is key only, so
  # this password only works in Cockpit.
  age.secrets.monitor-password.file = globals.secrets.monitor-password;
  users.users.monitor = {
    isNormalUser = true;
    extraGroups = ["systemd-journal"];
    hashedPasswordFile = config.age.secrets.monitor-password.path;
  };

  # Record logins in lastlog2.
  security.pam.services.cockpit.lastlog.enable = true;

  services.prometheus.exporters.process.settings.process_names = [
    {
      name = "Cockpit";
      comm = ["cockpit-ws" "cockpit-bridge" ".cockpit-bridge" "cockpit-session"];
    }
  ];

  networking.firewall.interfaces.${globals.vpn.interface}.allowedTCPPorts = [port];
}
