_: let
  keys = import ../../keys.nix;
in {
  imports = [./sefa.nix];

  # Users and passwords only come from this repo. Changes made with passwd or useradd on the host
  # are reverted on the next activation.
  users.mutableUsers = false;

  # No password, login only through sudo from a wheel user.
  users.users.root.hashedPassword = "!";

  # Colmena connects as this user, no password. The CI deploy key goes here too once
  # deploys move to Actions.
  users.users.deploy = {
    isNormalUser = true;
    extraGroups = ["wheel"];
    openssh.authorizedKeys.keys = map (user: user.ssh) keys.all-users;
  };
  nix.settings.trusted-users = ["deploy"];
}
