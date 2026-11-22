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
  inherit (globals.bot.container) address uid;
in {
  imports = [../../podman.nix ../image-signatures.nix];

  age.secrets.bot-token.file = globals.secrets "bot-token.age";
  age.secrets.api-key.file = globals.secrets "api-key.age";

  # Instead of the image's bun (globals.nix). It writes nothing.
  users.users.bot = {
    isSystemUser = true;
    inherit uid;
    group = "bot";
  };
  users.groups.bot.gid = uid;

  virtualisation.oci-containers.containers.bot = {
    image = "ghcr.io/psychonaut-station/bot:master";
    user = "${toString uid}:${toString uid}";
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
      # Caddy lets in only containers.subnet (the API's container-url)
      "--ip=${address}"
      # Hardening, it writes nothing
      "--cap-drop=all"
      "--security-opt=no-new-privileges"
      "--read-only"
      # A leak guard, not a budget
      "--memory=1g"
      ''--health-startup-cmd=["sleep", "20"]''
      "--health-startup-interval=2s"
      "--health-cmd=${health-check}"
      "--health-interval=30s"
    ];
  };

  systemd.services.podman-bot = {
    # Readable by the bot's group only
    preStart = ''
      install -m 0440 -g bot ${config-template} ${config-file}
      ${pkgs.replace-secret}/bin/replace-secret @BOT_TOKEN@ ${config.age.secrets.bot-token.path} ${config-file}
      ${pkgs.replace-secret}/bin/replace-secret @API_TOKEN@ ${config.age.secrets.api-key.path} ${config-file}
    '';
    restartTriggers = with config.age.secrets; [bot-token.file api-key.file];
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
