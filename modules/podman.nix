# Containers, run by podman as systemd services (podman-<name>.service). Service modules
# declare theirs in virtualisation.oci-containers.containers and import this module.
{globals, ...}: let
  storage = "/var/lib/containers";
in {
  imports = [./backup/options.nix];

  virtualisation.podman.enable = true;
  virtualisation.oci-containers.backend = "podman";

  # Pulls new images for containers labelled io.containers.autoupdate=registry and
  # restarts them, rolling back if that fails. "" drops the packaged daily schedule.
  systemd.timers.podman-auto-update = {
    wantedBy = ["timers.target"];
    timerConfig = {
      OnCalendar = ["" "*:0/5"]; # every 5 minutes
      RandomizedDelaySec = 0;
    };
  };

  # Images, so a reboot does not pull them all again. The registry has them, no backup.
  # Containers are recreated on every start and keep nothing here.
  environment.persistence.${globals.persist.system}.directories = [storage];
  psychonaut.backup.exclude = ["${globals.persist.system}${storage}"];

  # The firewall drops forwarded traffic (filterForward in base.nix), which includes
  # connections containers open to the outside (APIs, Discord). Replies and port
  # forwards to containers are already allowed. podman0 is podman's default network.
  # Not into the VPN: podman masquerades, so the peers would see the host connecting.
  networking.firewall.extraForwardRules = ''
    iifname "podman0" oifname != "${globals.vpn.interface}" accept comment "containers reach out, not into the VPN"
  '';

  # Program group for the process exporter (modules/monitoring), unused without it.
  # The programs inside containers are matched by the modules that run them.
  services.prometheus.exporters.process.settings.process_names = [
    {
      name = "podman";
      comm = ["podman" "conmon" "netavark" "aardvark-dns"];
    }
  ];
}
