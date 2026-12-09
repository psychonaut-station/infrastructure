# The flake's checks, run by `nix flake check`.
{
  pkgs,
  lib,
  self,
}: let
  check = name: tools: cmd:
    pkgs.runCommandLocal "check-${name}" {nativeBuildInputs = tools;} ''
      cd ${self}
      ${cmd}
      touch $out
    '';

  # Who each secret is encrypted to, from the rules the agenix CLI reads
  recipients = builtins.mapAttrs (_: rule: rule.publicKeys) (import ../secrets/agenix-rules.nix);

  # `nix flake check` only reads toplevel's `type`, so errors inside the system (a missing
  # attribute, an assertion) pass it. Each host's drvPath forces the whole eval, without its
  # context the check doesn't build the system.
  eval-host = host:
    pkgs.runCommandLocal "eval-${host}" {
      drv = builtins.unsafeDiscardStringContext self.nixosConfigurations.${host}.config.system.build.toplevel.drvPath;
    } "touch $out";
in
  {
    format = check "format" [pkgs.alejandra] "alejandra --check .";
    statix = check "statix" [pkgs.statix] "statix check .";
    deadnix = check "deadnix" [pkgs.deadnix] "deadnix --fail .";

    shellcheck = check "shellcheck" [pkgs.shellcheck pkgs.findutils] "find . -name '*.sh' -print0 | xargs -0 -r shellcheck -S warning";

    actions = check "actions" [pkgs.findutils pkgs.gnugrep] "bash ${./actions.sh}";

    secrets = check "secrets" [pkgs.python3] "cd secrets && python3 -I ${./secrets.py} ${pkgs.writeText "recipients" (builtins.toJSON recipients)}";

    secrets-test = check "secrets-test" [pkgs.python3 pkgs.age pkgs.openssh] "bash ${./secrets.test.sh} ${./secrets.py}";
    cloudflare-dns = check "cloudflare-dns" [pkgs.python3] "python3 -I ${./cloudflare-dns.test.py} ${../modules/cloudflare-dns/cloudflare-dns.py}";
    log-parser = check "log-parser" [pkgs.python3] "python3 -I ${./log-parser.test.py} ${../modules/psychonaut/game-logs/log-parser.py}";
  }
  // builtins.listToAttrs (map (host: lib.nameValuePair "eval-${host}" (eval-host host)) (builtins.attrNames self.nixosConfigurations))
