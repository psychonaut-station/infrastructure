# Event scripts chosen per instance. Each instance lists script files by path in its
# `event-scripts` (psychonaut.tgs.instances), every listed file is installed in
# /etc/tgstation-server.d/EventScripts under its own name. TGS runs everything there for every
# instance, so each script is wrapped: it runs only for the instances that list it and exits 0
# for the others.
{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (config.psychonaut.tgs) instances;
  tgs = config.services.tgstation-server;

  # TGS's events (EventType.cs at the pinned tgstation-server input). It lists the *.sh files
  # in a scripts directory and runs those whose name starts with the event's.
  events = [
    "RepoResetOrigin"
    "RepoCheckout"
    "RepoFetch"
    "RepoMergePullRequest"
    "PreSynchronize"
    "ByondInstallStart"
    "EngineInstallStart"
    "ByondInstallFail"
    "EngineInstallFail"
    "ByondActiveVersionChange"
    "EngineActiveVersionChange"
    "PreCompile"
    "CompileCancelled"
    "CompileFailure"
    "PostCompile"
    "InstanceAutoUpdateStart"
    "RepoMergeConflict"
    "DeploymentComplete"
    "WatchdogShutdown"
    "WatchdogDetach"
    "WatchdogLaunch"
    "WatchdogCrash"
    "WorldEndProcess"
    "WorldReboot"
    "WorldPrime"
    "DreamDaemonLaunch"
    "RepoSubmoduleUpdate"
    "PreDreamMaker"
    "DeploymentCleanup"
    "DeploymentActivation"
    "EngineInstallComplete"
    "DreamDaemonPreLaunch"
  ];
  # The codebase's own, triggered with world.TgsTriggerEvent. TGS matches them by prefix too.
  custom-events = [
    "tg-Roundend"
    "tg-PreConfigReload"
  ];

  # Every script some instance lists
  scripts = lib.unique (lib.concatMap (instance: instance.event-scripts) instances);
  name = baseNameOf;
  instances-of = script: builtins.filter (instance: builtins.elem script instance.event-scripts) instances;
  # For the messages
  listed-by = script: toString (map (instance: instance.name) (instances-of script));

  wrap = script: let
    names = map (instance: instance.name) (instances-of script);
  in
    pkgs.writeShellScript (name script) ''
      # TGS_INSTANCE_ROOT is the instance's directory under instances-path
      case "$(basename "$TGS_INSTANCE_ROOT")" in
        ${lib.concatMapStringsSep "|" lib.escapeShellArg names}) ;;
        *) exit 0 ;;
      esac
      # An executable copy, the repository's files aren't
      exec ${pkgs.writeScript (name script) (builtins.readFile script)} "$@"
    '';
in {
  assertions =
    lib.concatMap (script: [
      {
        assertion = lib.hasSuffix ".sh" (name script) && lib.any (event: lib.hasPrefix event (name script)) (events ++ custom-events);
        message = "Event script ${toString script} (listed by ${listed-by script}) must be named <event>*.sh, with a TGS event or one in custom-events, or TGS never runs it";
      }
      {
        assertion = lib.hasPrefix "#!" (builtins.readFile script);
        message = "Event script ${toString script} (listed by ${listed-by script}) needs a shebang, TGS runs it directly";
      }
      {
        assertion = builtins.length (builtins.filter (other: name other == name script) scripts) == 1;
        message = "Event script ${toString script} (listed by ${listed-by script}) has the same name as another one, both would be /etc/tgstation-server.d/EventScripts/${name script}";
      }
    ])
    scripts;

  environment.etc = builtins.listToAttrs (map (script:
    lib.nameValuePair "tgstation-server.d/EventScripts/${name script}" {
      source = wrap script;
      group = tgs.groupname;
      mode = "0750";
    })
  scripts);
}
