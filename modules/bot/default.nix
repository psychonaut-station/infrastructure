# The Discord bot (github.com/psychonaut-station/bot, Bun). Its CI publishes
# ghcr.io/psychonaut-station/bot:master on every push to master, podman auto-update
# (podman.nix) deploys it within minutes.
{
  config,
  lib,
  pkgs,
  globals,
  ...
}: let
  health-check = ''["pgrep", "-f", "src/index.ts"]'';
  # the container module's RuntimeDirectory
  config-file = "/run/bot/config.toml";
  config-template = (pkgs.formats.toml {}).generate "bot-config.toml" (import ./config.nix {inherit globals;});
in {
  imports = [../podman.nix];

  age.secrets.bot-token.file = ../../secrets/bot-token.age;
  age.secrets.bot-api-token.file = ../../secrets/bot-api-token.age;

  virtualisation.oci-containers.containers.bot = {
    image = "ghcr.io/psychonaut-station/bot:master";
    labels."io.containers.autoupdate" = "registry";
    volumes = [
      "${config-file}:/app/config.toml:ro"
      # Built offline from the game's character archive (the bot repository's tools/build-db.ts).
      "${./guesswho.db}:/app/data/guesswho.db:ro"
    ];
    # Started once the bot has run for 20s, a crash while logging in fails the restart,
    # so auto-update goes back. Podman is ready at the first passing check, hence a wait.
    podman.sdnotify = "healthy";
    extraOptions = [
      ''--health-startup-cmd=["sleep", "20"]''
      "--health-startup-interval=2s"
      "--health-cmd=${health-check}"
      "--health-interval=30s"
    ];
  };

  systemd.services.podman-bot = {
    # Readable by the image's bun group (1000) only
    preStart = ''
      install -m 0440 -g 1000 ${config-template} ${config-file}
      ${pkgs.replace-secret}/bin/replace-secret @BOT_TOKEN@ ${config.age.secrets.bot-token.path} ${config-file}
      ${pkgs.replace-secret}/bin/replace-secret @API_TOKEN@ ${config.age.secrets.bot-api-token.path} ${config-file}
    '';
    serviceConfig.TimeoutStartSec = lib.mkForce "5min";
  };

  # Program group for the process exporter (modules/monitoring), unused without it.
  # Before the TGS build group, which matches every bun by name.
  services.prometheus.exporters.process.settings.process_names = lib.mkBefore [
    {
      name = "bot";
      cmdline = ["src/index\\.ts"];
    }
  ];
}
