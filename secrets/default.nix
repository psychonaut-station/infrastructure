# globals.secrets for a host: its rules in agenix-rules.nix, by name
host: let
  inherit (builtins) filter attrNames head listToAttrs;
  paths = filter (path: dirOf path == host) (attrNames (import ./agenix-rules.nix));
  name = path: let
    match = builtins.match "${host}/(.+)\\.age" path;
  in
    if match == null
    then throw "secrets/agenix-rules.nix: ${path} doesn't end in .age"
    else head match;
in
  listToAttrs (map (path: {
      name = name path;
      value = ./${path};
    })
    paths)
