# The bot's config.toml. The store is world readable, the tokens are placeholders,
# default.nix fills them in from agenix when the service starts.
{globals}: let
  cfg = globals.bot;
in {
  bot_token = "@BOT_TOKEN@";
  application_id = cfg.application-id;
  guild_id = cfg.guild-id;
  data_dir = "/app/data";
  log = {
    path = "/dev/null"; # journald keeps the same log from stdout
    colorize = false;
    verify_channel = cfg.channels.verify;
    submissions_channel = cfg.channels.submissions;
  };
  api = {
    url = "https://${globals.api.domain}/v2";
    token = "@API_TOKEN@";
  };
  submission = {
    inherit (cfg.submission) role questions;
    help_thread = cfg.submission.help-thread;
  };
}
