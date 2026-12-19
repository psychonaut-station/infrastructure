# The flake's checks, run by `nix flake check`, in three groups. lint is style and static analysis,
# integrity the repository's own state and unit our scripts' behavior.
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
  import ./lint args // import ./integrity args // import ./unit args
