{pkgs, ...}: {
  nix = {
    settings = {
      experimental-features = ["nix-command" "flakes"];
      trusted-users = ["@wheel"];
      allowed-users = ["@wheel"];
    };
    channel.enable = false;
    gc = {
      automatic = true;
      dates = "daily";
      options = "--delete-older-than 7d";
    };
    optimise.automatic = true;
    # Builds on the host (deploys) get only CPU and disk time the game leaves
    daemonCPUSchedPolicy = "idle";
    daemonIOSchedClass = "idle";
  };

  time.timeZone = "Etc/UTC";
  i18n.defaultLocale = "en_US.UTF-8";

  # Each module declares its open ports next to the service, NixOS merges the lists.
  # Full list: nix eval .#nixosConfigurations.<host>.config.networking.firewall
  networking.useNetworkd = true;
  networking.nftables.enable = true;
  networking.firewall = {
    enable = true;
    rejectPackets = false;
    filterForward = true; # This option only works with the nftables based firewall.
  };

  security.sudo.wheelNeedsPassword = false;
  # Only wheel may run it, so a service user can't reach a sudo bug
  security.sudo.execWheelOnly = true;
  zramSwap.enable = true;

  environment.systemPackages = with pkgs; [
    btop
    git
    htop
    jq
    ncdu
    neovim
    ripgrep
    tmux
  ];
}
