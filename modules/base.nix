{pkgs, ...}: {
  nix = {
    settings = {
      experimental-features = ["nix-command" "flakes"];
      trusted-users = ["@wheel"];
    };
    channel.enable = false;
    gc = {
      automatic = true;
      dates = "daily";
      options = "--delete-older-than 7d";
    };
    optimise.automatic = true;
  };

  time.timeZone = "Etc/UTC";
  i18n.defaultLocale = "en_US.UTF-8";

  # Each module declares its open ports next to the service, NixOS merges the lists.
  # Full list: nix eval .#nixosConfigurations.<host>.config.networking.firewall
  #
  # Note that if you have Docker enabled you will not be able to use nftables without intervention.
  # Docker uses iptables internally to setup NAT for containers.
  # This module disables the ip_tables kernel module, however Docker automatically loads the module.
  # Please see https://github.com/NixOS/nixpkgs/issues/24318#issuecomment-289216273 for more information.
  networking.nftables.enable = true;
  networking.firewall = {
    enable = true;
    rejectPackets = true; # false
    filterForward = true; # This option only works with the nftables based firewall.
  };

  security.sudo.wheelNeedsPassword = false;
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
