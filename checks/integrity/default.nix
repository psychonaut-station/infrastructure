# Checks that the repository's own state holds
{
  pkgs,
  check,
}: let
  # Who each secret is encrypted to, from the rules the agenix CLI reads
  recipients = builtins.toJSON (builtins.mapAttrs (_: rule: rule.publicKeys) (import ../../secrets/agenix-rules.nix));
in {
  secrets = check "secrets" [pkgs.python3] "cd secrets && python3 -I ${./secrets.py} ${pkgs.writeText "recipients" recipients}";
}
