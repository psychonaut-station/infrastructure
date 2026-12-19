# Style and static analysis of the repository's files
{
  pkgs,
  check,
}: {
  format = check "format" [pkgs.alejandra] "alejandra --check .";
  statix = check "statix" [pkgs.statix] "statix check .";
  deadnix = check "deadnix" [pkgs.deadnix] "deadnix --fail .";

  shellcheck = check "shellcheck" [pkgs.shellcheck pkgs.findutils] "find . -name '*.sh' -print0 | xargs -0 -r shellcheck -S warning";

  # actionlint also runs shellcheck on the workflows' run blocks when it is on PATH. It finds the
  # workflows and its config through .git, which the flake's source lacks, so both are named.
  actionlint = check "actionlint" [pkgs.actionlint pkgs.shellcheck] "actionlint -config-file .github/actionlint.yaml .github/workflows/*.yml";

  # The online audits need GitHub's API, which the sandbox can't reach.
  zizmor = check "zizmor" [pkgs.zizmor] "zizmor --offline --persona pedantic .github";
}
