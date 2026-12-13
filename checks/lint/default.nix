# Style and static analysis of the repository's files
{
  pkgs,
  check,
}: {
  format = check "format" [pkgs.alejandra] "alejandra --check .";
  statix = check "statix" [pkgs.statix] "statix check .";
  deadnix = check "deadnix" [pkgs.deadnix] "deadnix --fail .";

  shellcheck = check "shellcheck" [pkgs.shellcheck pkgs.findutils] "find . -name '*.sh' -print0 | xargs -0 -r shellcheck -S warning";

  actions = check "actions" [pkgs.findutils pkgs.gnugrep] "bash ${./actions.sh}";
}
