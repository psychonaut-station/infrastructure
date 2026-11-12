_: let
  keys = import ../keys.nix;
in {
  # Users and passwords only come from this repo. Changes made with passwd or useradd
  # on the host are reverted on the next activation.
  users.mutableUsers = false;

  # No password, login only through sudo from a wheel user.
  users.users.root.hashedPassword = "!";

  # No password: sudo needs none, so a password here would act as a root password.
  # Emergencies go through the provider's rescue system.
  users.users.sefa = {
    isNormalUser = true;
    extraGroups = ["wheel"];
    openssh.authorizedKeys.keys = keys.all-users;
  };

  # Colmena connects as this user, no password. The CI deploy key goes here too once
  # deploys move to Actions.
  users.users.deploy = {
    isNormalUser = true;
    extraGroups = ["wheel"];
    openssh.authorizedKeys.keys = keys.all-users;
  };
  nix.settings.trusted-users = ["deploy"];
}
