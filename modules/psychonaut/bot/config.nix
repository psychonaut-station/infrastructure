# The bot's config.toml. The store is world readable, the tokens are placeholders,
# default.nix fills them in from agenix when the service starts.
{globals}: with globals.bot; {
  bot_token = "@BOT_TOKEN@";
  application_id = application-id;
  guild_id = guild-id;
  data_dir = "/app/data";
  log = {
    path = "/dev/null"; # journald keeps the same log from stdout
    colorize = false;
    verify_channel = channels.verify;
    submissions_channel = channels.submissions;
  };
  api = {
    url = "https://${globals.api.domain}/v2";
    token = "@API_TOKEN@";
  };
  submission = {
    inherit (submission) role questions;
    help_thread = submission.help-thread;
  };
}
