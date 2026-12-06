# The bot's config.toml, without what its module sets by default.
{globals}:
with globals.bot; {
  application_id = application-id;
  guild_id = guild-id;
  log = {
    colorize = false;
    verify_channel = channels.verify;
    submissions_channel = channels.submissions;
  };
  api.url = "http://127.0.0.1:${toString globals.api.port}/v2";
  submission = {
    inherit (submission) role questions;
    help_thread = submission.help-thread;
  };
}
