# The game's config from a git repository (ours: psychonaut-station/server-config), for the
# TGS instances that enable psychonaut.tgs.instances.*.server-config. Their
# Configuration/GameStaticFiles/config, which TGS links into every deployment as `config`,
# becomes a checkout of it, updated before DreamDaemon starts, at the end of each round
# (the codebase's tg-Roundend event, the next round reads it) and before an admin reloads
# the config (tg-PreConfigReload). Secret files and this host's overrides are linked in,
# secret entries written next to them.
{
  config,
  lib,
  pkgs,
  globals,
  ...
}: let
  inherit (lib) mkOption types;
  tgs = config.services.tgstation-server;
  instances = builtins.filter (instance: instance.server-config.enable) config.psychonaut.tgs.instances;
  # Each only runs update-server-config
  scripts = [
    ./DreamDaemonPreLaunch-server-config.sh
    ./tg-Roundend-server-config.sh
    ./tg-PreConfigReload-server-config.sh
  ];
  secret-name = instance: file: "server-config-${instance.name}-${file}";
  entry-secret-name = instance: entry: "server-config-${instance.name}-entry-${entry}";
  entries-file = "secret_entries.txt";

  update = instance: let
    cfg = instance.server-config;
    # The include on its own line, whether or not the host's lines end with a newline
    overrides =
      pkgs.writeText "dev_overrides.txt" (cfg.overrides
        + lib.optionalString (cfg.secret-entries != {}) "\n$include ${entries-file}\n");
    secret-paths =
      lib.mapAttrsToList (file: _: config.age.secrets.${secret-name instance file}.path) cfg.secrets
      ++ lib.mapAttrsToList (entry: _: config.age.secrets.${entry-secret-name instance entry}.path) cfg.secret-entries;
  in
    pkgs.writeShellApplication {
      name = "update-server-config-${instance.name}";
      runtimeInputs = with pkgs; [coreutils findutils git];
      text = ''
        dir="$TGS_INSTANCE_ROOT/Configuration/GameStaticFiles/config"
        mkdir -p "$dir"
        cd "$dir"

        # A directory copied by hand becomes a checkout too, files the repository doesn't have stay
        git -c init.defaultBranch=master init --quiet
        if timeout 120 git fetch --quiet --depth 1 ${lib.escapeShellArgs [cfg.repository cfg.branch]}; then
          git reset --quiet --hard FETCH_HEAD
        elif git rev-parse --quiet --verify HEAD >/dev/null; then
          # Keeps the last one, since a failed DreamDaemonPreLaunch script stops the launch
          echo "Fetching the server config failed, keeping $(git rev-parse --short HEAD)" >&2
        else
          echo "Fetching the server config failed and there is no earlier one" >&2
          exit 1
        fi

        # A secret agenix didn't decrypt fails the run, before anything is changed, instead
        # of becoming a dangling link or an empty value
        for secret in ${lib.escapeShellArgs secret-paths}; do
          if [[ ! -r $secret ]]; then
            echo "$secret is missing" >&2
            exit 1
          fi
        done

        # Our links are made again, so one no longer declared goes. -f replaces a file put there by hand.
        find . -maxdepth 1 -type l \( -lname '${config.age.secretsDir}/*' -o -lname '${builtins.storeDir}/*' \) -delete
        ${lib.concatStrings (lib.mapAttrsToList (file: _: ''
            ln -sf ${config.age.secrets.${secret-name instance file}.path} ${lib.escapeShellArg file}
          '')
          cfg.secrets)}
        ${lib.optionalString (cfg.overrides != "" || cfg.secret-entries != {}) "ln -sf ${overrides} dev_overrides.txt"}

        # Read into a variable first, so a failed read leaves the last file
        ${
          if cfg.secret-entries == {}
          then "rm -f ${entries-file}"
          else ''
            entries=""
            ${lib.concatStrings (lib.mapAttrsToList (entry: _: ''
                value=$(cat ${config.age.secrets.${entry-secret-name instance entry}.path})
                entries+="${entry} $value"$'\n'
              '')
              cfg.secret-entries)}
            (umask 077 && printf '%s' "$entries" >${entries-file})
          ''
        }

        echo "Server config at $(git rev-parse --short HEAD)"
      '';
    };

  # The event scripts find it on TGS's PATH
  update-server-config = pkgs.writeShellScriptBin "update-server-config" ''
    case "$(basename "$TGS_INSTANCE_ROOT")" in
      ${lib.concatMapStrings (instance: ''
        ${lib.escapeShellArg instance.name}) exec ${lib.getExe (update instance)} ;;
      '')
      instances}
      *) echo "No server config for this instance" >&2; exit 1 ;;
    esac
  '';
in {
  imports = [../../tgs ../../backup/options.nix];

  options.psychonaut.tgs.instances = mkOption {
    type = types.listOf (types.submodule (instance: {
      options.server-config = {
        enable = lib.mkEnableOption "the game's config from a git repository";
        repository = mkOption {
          type = types.str;
          default = "https://github.com/psychonaut-station/server-config";
          description = "The repository, must be public because it is fetched without credentials.";
        };
        branch = mkOption {
          type = types.str;
          default = "master";
          description = "The branch the game runs.";
        };
        secrets = mkOption {
          type = types.attrsOf types.path;
          default = {};
          example = lib.literalExpression ''{"comms.txt" = globals.secrets.game-comms;}'';
          description = ''
            Files the repository leaves out (its .gitignore), by name in the config directory,
            each an agenix file. Linked to its decrypted copy, readable by TGS's user only.
          '';
        };
        overrides = mkOption {
          type = types.lines;
          default = "";
          description = ''
            This host's config lines, as dev_overrides.txt, which the game loads after
            config.txt and its includes. A later value wins.
          '';
        };
        secret-entries = mkOption {
          type = types.attrsOf types.path;
          default = {};
          example = lib.literalExpression ''{APITOKEN = globals.secrets.api-exposed-key;}'';
          description = ''
            Config entries whose value is an agenix file's, a bare value shared with
            another service. Written to ${entries-file} (0600, left out of the backups),
            which dev_overrides.txt includes last, so they win over config.txt, its includes
            and the overrides. The game loads only ezdb.txt after them, if the directory has
            one (tgstation's tools/ezdb writes it).
          '';
        };
      };
      config.event-scripts = lib.mkIf instance.config.server-config.enable scripts;
    }));
  };

  config = {
    systemd.services.tgstation-server.path = [update-server-config];

    age.secrets = builtins.listToAttrs (lib.concatMap (instance:
      lib.mapAttrsToList (file: path:
        lib.nameValuePair (secret-name instance file) {
          file = path;
          owner = tgs.username;
          group = tgs.groupname;
        })
      instance.server-config.secrets
      ++ lib.mapAttrsToList (entry: path:
        lib.nameValuePair (entry-secret-name instance entry) {
          file = path;
          owner = tgs.username;
          group = tgs.groupname;
        })
      instance.server-config.secret-entries)
    instances);

    psychonaut.backup.exclude = let
      dir = "${globals.persist.system}${globals.tgs.instances-path}/*/Configuration/GameStaticFiles/config";
    in [
      "${dir}/.git" # fetched again on the next run
      "${dir}/${entries-file}" # secrets, written again on the next run
    ];
  };
}
