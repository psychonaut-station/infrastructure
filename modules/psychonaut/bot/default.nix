# The Discord bot (github.com/psychonaut-station/bot, Bun): its flake's package and
# NixOS module (services.psychonaut-bot), with our sandbox on top.
{
  inputs,
  config,
  lib,
  globals,
  ...
}: {
  imports = [inputs.psychonaut-bot.nixosModules.default];

  age.secrets.bot-token.file = globals.secrets.bot-token;
  age.secrets.api-key.file = globals.secrets.api-key;

  services.psychonaut-bot = {
    enable = true;
    botTokenFile = config.age.secrets.bot-token.path;
    apiKeyFile = config.age.secrets.api-key.path;
    config = import ./config.nix {inherit globals;};
    # Built offline from the game's character archive (the bot repository's tools/build-db.ts).
    guessDatabase = ./guesswho.db;
  };

  systemd.services.psychonaut-bot = {
    # A new key leaves the unit unchanged (same /run/agenix paths)
    restartTriggers = with config.age.secrets; [bot-token.file api-key.file];
    serviceConfig = import ../../../lib/hardening.nix {
      # Bun's JIT. Without it Bun runs in its interpreter, ~7x slower on hot code.
      MemoryDenyWriteExecute = false;
      # Leak guard
      MemoryMax = "1G";
      # Discord over the internet, the API over localhost
      IPAddressDeny = globals.private-ranges;
    };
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
