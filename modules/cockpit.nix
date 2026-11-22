{
  config,
  globals,
  ...
}: let
  inherit (globals.cockpit) port;
in {
  # Monitoring only. Closed to the outside, reached over the VPN or an SSH tunnel.
  services.cockpit = {
    enable = true;
    inherit port;
    openFirewall = false;
    # Cockpit rejects the websocket from any other address the page was opened on.
    # The module already allows localhost (SSH tunnel), add the VPN address.
    allowed-origins = ["https://${globals.vpn.address}:${toString port}"];
  };

  # The Cockpit login. Not in wheel, so it can watch but not administer: metrics and
  # unit states are world readable, systemd-journal grants every service's logs.
  # No SSH keys and SSH is key only, so this password only works in Cockpit.
  age.secrets.monitor-password.file = globals.secrets "monitor-password.age";
  users.users.monitor = {
    isNormalUser = true;
    extraGroups = ["systemd-journal"];
    hashedPasswordFile = config.age.secrets.monitor-password.path;
  };

  # Record logins in lastlog2.
  security.pam.services.cockpit.lastlog.enable = true;

  # Program group for the process exporter (modules/monitoring), unused without it
  services.prometheus.exporters.process.settings.process_names = [
    {
      name = "Cockpit";
      comm = ["cockpit-ws" "cockpit-bridge" ".cockpit-bridge" "cockpit-session"];
    }
  ];

  networking.firewall.interfaces.${globals.vpn.interface}.allowedTCPPorts = [port];
}
