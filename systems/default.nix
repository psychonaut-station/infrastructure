# The hosts: every directory here, each a Colmena node
let
  entries = builtins.readDir ./.;
in
  builtins.filter (name: entries.${name} == "directory") (builtins.attrNames entries)
