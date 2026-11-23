# Event scripts chosen per instance. TGS runs everything in /etc/tgstation-server.d/EventScripts
# for every instance, so each script is wrapped in a way that it runs only for the instances that
# list its name in their `event-scripts` (psychonaut.tgs.instances) and exits 0 for the others.
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.psychonaut.tgs.event-scripts;
  tgs = config.services.tgstation-server;

  # The instances that chose a script
  instances-of = name: builtins.filter (instance: builtins.elem name instance.event-scripts) config.psychonaut.tgs.instances;

  wrap = name: script: let
    names = map (instance: instance.name) (instances-of name);
  in
    pkgs.writeShellScript name ''
      # TGS_INSTANCE_ROOT is the instance's directory under instances-path
      case "$(basename "$TGS_INSTANCE_ROOT")" in
        ${lib.concatMapStringsSep "|" lib.escapeShellArg names}) ;;
        *) exit 0 ;;
      esac
      exec ${script} "$@"
    '';

  chosen = lib.filterAttrs (name: _: instances-of name != []) cfg;
in {
  options.psychonaut.tgs.event-scripts = lib.mkOption {
    type = lib.types.attrsOf lib.types.path;
    default = {};
    description = ''
      Event scripts by file name (TGS runs those whose name starts with the event's, like
      `PreCompile.sh` or `WorldReboot-game-logs.sh`). Executable, with a shebang.
      An instance runs the ones it lists in its `event-scripts` (psychonaut.tgs.instances).
    '';
  };

  config = {
    assertions =
      map (instance: let
        unknown = lib.subtractLists (builtins.attrNames cfg) instance.event-scripts;
      in {
        assertion = unknown == [];
        message = "TGS instance ${instance.name} lists event scripts no module declares: '${toString unknown}'";
      })
      config.psychonaut.tgs.instances;

    environment.etc = lib.mapAttrs' (name: script:
      lib.nameValuePair "tgstation-server.d/EventScripts/${name}" {
        source = wrap name script;
        group = tgs.groupname;
        mode = "0750";
      })
    chosen;
  };
}
