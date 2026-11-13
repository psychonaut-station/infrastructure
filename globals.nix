{
  # / is rolled back to empty on every boot (modules/impermanence.nix).
  # State survives only on the persistent dataset mounted at `root`.
  persist = rec {
    root = "/persist";
    # Where environment.persistence keeps the directories it bind-mounts back into place
    system = "${root}/system";
  };
  cockpit.port = 9090;
  db.port = 3306;
  ssh = {
    port = 22;
    openFirewall = true; # false
  };
  tgs = rec {
    port = 5000;
    game-port = 3131;
    root-path = "/var/lib/tgstation-server";
    instances-path = "${root-path}/instances";
  };
  vpn = {
    interface = "wg0";
    port = 51820;
    address = "10.248.0.1";
    peers = [
      {
        name = "sefa";
        address = "10.248.0.2";
        public-key = "ZEl5AlYsFAw/mjOzxjo5QY/zqs9SwJpB4jVTUWDf+0U=";
      }
    ];
  };
}
