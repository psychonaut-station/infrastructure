# The flake's checks, run by `nix flake check`: lint (style and static analysis) and integrity
# (the repository's rules and our scripts' behavior).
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
  args = {inherit pkgs check;};
in
  import ./lint args // import ./integrity args
