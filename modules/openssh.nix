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
      # Post-quantum hybrid only (ML-KEM-768 + X25519). A client that has the ML-DSA keys below
      # has it too, so nothing else is needed.
      KexAlgorithms = ["mlkem768x25519-sha256"];
      # Host and login keys are ML-DSA-44 + Ed25519 hybrids (keys.nix), nothing else is accepted
      HostKeyAlgorithms = "ssh-mldsa44-ed25519";
      PubkeyAcceptedAlgorithms = "ssh-mldsa44-ed25519";
    };
    # Read straight from the persistent dataset, which is mounted in the initrd.
    # keys.nix lists its public half. Generated on first boot if missing.
    hostKeys = [
      {
        path = "${globals.persist.root}/ssh/ssh_host_mldsa44_ed25519_key";
        type = "mldsa44-ed25519";
      }
    ];
  };
  # A restored host keeps its identity
  psychonaut.backup.include = ["${globals.persist.root}/ssh"];

  # Record SSH logins in lastlog2
  security.pam.services.sshd.lastlog.enable = true;
  environment.persistence.${globals.persist.system}.directories = ["/var/lib/lastlog"];
  psychonaut.backup.skip = ["${globals.persist.system}/var/lib/lastlog"];

  networking.firewall.interfaces.${globals.vpn.interface}.allowedTCPPorts = [globals.ssh.port];
}
