{
  pkgs,
  globals,
  ...
}: let
  keys = import ../../keys.nix;
in {
  imports = [../zsh.nix ../backup/options.nix];

  users.users.sefa = {
    isNormalUser = true;
    extraGroups = ["wheel"];
    openssh.authorizedKeys.keys = [keys.users.sefa.ssh];
    shell = pkgs.zsh;
  };

  # The rest of the home is gone after a reboot
  environment.persistence.${globals.persist.system}.users.sefa.directories = [
    {
      directory = ".local/state/zsh"; # history (modules/shell/zsh.nix)
      mode = "0700";
    }
    ".local/share/zoxide"
  ];
  # Only convenience, nothing to restore
  psychonaut.backup.skip = ["${globals.persist.system}/home/sefa"];
}
