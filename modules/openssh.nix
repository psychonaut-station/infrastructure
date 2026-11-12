{globals, ...}: {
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
  };

  # Record SSH logins in lastlog2
  security.pam.services.sshd.lastlog.enable = true;

  networking.firewall.interfaces.${globals.vpn.interface}.allowedTCPPorts = [globals.ssh.port];
}
