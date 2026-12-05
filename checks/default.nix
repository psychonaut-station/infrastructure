# The flake's checks, run by `nix flake check`.
{
  pkgs,
  self,
}: let
  check = name: tools: cmd:
    pkgs.runCommandLocal "check-${name}" {nativeBuildInputs = tools;} ''
      cd ${self}
      ${cmd}
      touch $out
    '';

  check-with-json = name: tools: files: cmd:
    pkgs.runCommandLocal "check-${name}" ({
        nativeBuildInputs = tools;
        passAsFile = builtins.attrNames files;
      }
      // (builtins.mapAttrs (_: v: builtins.toJSON v) files))
    ''
      cd ${self}
      ${cmd}
      touch $out
    '';

  # Who each secret is encrypted to, from the rules the agenix CLI reads
  recipients = builtins.mapAttrs (_: rule: rule.publicKeys) (import ../secrets/agenix-rules.nix);

  # `nix flake check` only reads toplevel's `type`, so errors inside the system (a
  # missing attribute, an assertion) pass it. Each host's drvPath forces the whole
  # eval, without its context the check doesn't build the system.
  eval-hosts = builtins.listToAttrs (map (host: {
      name = "eval-${host}";
      value = pkgs.runCommandLocal "eval-${host}" {
        drv = builtins.unsafeDiscardStringContext self.nixosConfigurations.${host}.config.system.build.toplevel.drvPath;
      } "touch $out";
    })
    (import ../systems));
in
  {
    format = check "format" [pkgs.alejandra] "alejandra --check .";
    statix = check "statix" [pkgs.statix] "statix check .";
    deadnix = check "deadnix" [pkgs.deadnix] "deadnix --fail .";

    shellcheck = check "shellcheck" [pkgs.shellcheck pkgs.findutils] "find . -name '*.sh' -print0 | xargs -0 -r shellcheck -S warning";

    actions = check "actions" [pkgs.findutils pkgs.gnugrep] "bash ${./actions.sh}";

    secrets = check-with-json "secrets" [pkgs.python3] {inherit recipients;} "cd secrets && python3 -I ${./secrets.py} $recipientsPath";

    # Tests of the scripts
    secrets-test = check "secrets-test" [pkgs.python3 pkgs.age pkgs.openssh] "bash ${./secrets.test.sh} ${./secrets.py}";
    log-parser = check "log-parser" [pkgs.python3] "python3 -I ${./log-parser.test.py} ${../modules/psychonaut/game-logs/log-parser.py}";
  }
  // eval-hosts
