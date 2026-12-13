# The secrets match their rules, and our scripts do what they should
{
  pkgs,
  check,
}: let
  # Who each secret is encrypted to, from the rules the agenix CLI reads
  recipients = builtins.toJSON (builtins.mapAttrs (_: rule: rule.publicKeys) (import ../../secrets/agenix-rules.nix));
in {
  secrets = check "secrets" [pkgs.python3] "cd secrets && python3 -I ${./secrets.py} ${pkgs.writeText "recipients" recipients}";

  secrets-test = check "secrets-test" [pkgs.python3 pkgs.age pkgs.openssh] "bash ${./secrets.test.sh} ${./secrets.py}";
  cloudflare-dns = check "cloudflare-dns" [pkgs.python3] "python3 -I ${./cloudflare-dns.test.py} ${../../modules/cloudflare-dns/cloudflare-dns.py}";
  log-parser = check "log-parser" [pkgs.python3] "python3 -I ${./log-parser.test.py} ${../../modules/psychonaut/game-logs/log-parser.py}";
}
