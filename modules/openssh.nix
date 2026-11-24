{globals, ...}: {
  imports = [./backup/options.nix];

  services.openssh = {
    enable = true;
    ports = [globals.ssh.port];
    openFirewall = globals.ssh.openFirewall;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      ChallengeResponseAuthentication = false;
      PermitRootLogin = "prohibit-password";
    };
    # Read straight from the persistent dataset, which is mounted in the initrd.
    # agenix decrypts the secrets with it during activation, before impermanence's bind mounts.
    # keys.nix lists its public half. Generated on first boot if missing.
    hostKeys = [
      {
        path = "${globals.persist.root}/ssh/ssh_host_ed25519_key";
        type = "ed25519";
      }
    ];
  };
  # A restored host keeps its identity and can decrypt its secrets (agenix)
  psychonaut.backup.include = ["${globals.persist.root}/ssh"];

  # Record SSH logins in lastlog2
  security.pam.services.sshd.lastlog.enable = true;
  environment.persistence.${globals.persist.system}.directories = ["/var/lib/lastlog"];
  psychonaut.backup.skip = ["${globals.persist.system}/var/lib/lastlog"];

  networking.firewall.interfaces.${globals.vpn.interface}.allowedTCPPorts = [globals.ssh.port];
}
