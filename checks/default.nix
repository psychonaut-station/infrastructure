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
    (import ../globals.nix "").hosts);
in
  {
    format = check "format" [pkgs.alejandra] "alejandra --check .";
    statix = check "statix" [pkgs.statix] "statix check .";
    deadnix = check "deadnix" [pkgs.deadnix] "deadnix --fail .";

    shellcheck =
      check "shellcheck" [pkgs.shellcheck pkgs.findutils]
      "find . -name '*.sh' -print0 | xargs -0 -r shellcheck -S warning";

    actions = check "actions" [pkgs.findutils pkgs.gnugrep] "bash ${./actions.sh}";

    secrets =
      pkgs.runCommandLocal "check-secrets" {
        nativeBuildInputs = [pkgs.python3];
        recipients = builtins.toJSON recipients;
        passAsFile = ["recipients"];
      } ''
        cd ${self}/secrets
        python3 -I ${./secrets.py} "$recipientsPath"
        touch $out
      '';
  }
  // eval-hosts
