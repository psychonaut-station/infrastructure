# Our scripts run on made-up input, each against its own test
{
  pkgs,
  check,
}: {
  secrets-test = check "secrets-test" [pkgs.python3 pkgs.age pkgs.openssh] "bash ${./secrets.test.sh} ${../integrity/secrets.py}";
  cloudflare-dns = check "cloudflare-dns" [pkgs.python3] "python3 -I ${./cloudflare-dns.test.py} ${../../modules/cloudflare-dns/cloudflare-dns.py}";
  log-parser = check "log-parser" [pkgs.python3] "python3 -I ${./log-parser.test.py} ${../../modules/psychonaut/game-logs/log-parser.py}";
  game-logs-archive = check "game-logs-archive" [pkgs.python3 pkgs.rclone] "python3 -I ${./game-logs-archive.test.py} ${../../modules/psychonaut/game-logs/archive.py}";
}
