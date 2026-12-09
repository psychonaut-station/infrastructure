# The TGS instances of this host, set in systems/<host>. Imported by the modules that read them, so
# they work without TGS too. Modules add their own fields by declaring psychonaut.tgs.instances
# again with a submodule (the API: title, connection address).
{
  config,
  lib,
  ...
}: let
  cfg = config.psychonaut.tgs;
  inherit (lib) mkOption types;

  # Values listed more than once
  duplicates = values: lib.unique (builtins.filter (value: lib.count (v: v == value) values > 1) values);

  instance = args: {
    options = {
      name = mkOption {
        type = types.str;
        description = "The instance's directory under instances-path.";
      };
      port = mkOption {
        type = types.port;
        description = "DreamDaemon's port, must match the instance's setting.";
      };
      database = {
        name = mkOption {
          type = types.str;
          default = "";
          description = "The game's own database, created empty (its schema comes from the codebase). Empty for none.";
        };
        password = mkOption {
          type = types.nullOr types.path;
          default = null;
          description = ''
            The password of the game's MariaDB user (an agenix file, a bare value), which gets
            all privileges on its database. null: no user, the game doesn't use its database.
          '';
        };
        user = mkOption {
          type = types.str;
          default = "game-${args.config.name}";
          defaultText = lib.literalExpression ''"game-''${name}"'';
          description = "The game's MariaDB user, made when database.password is set.";
        };
      };
      event-scripts = mkOption {
        type = types.listOf types.path;
        default = [];
        description = "Event script files it runs (modules/tgs/event-scripts.nix), by path. They depend on the codebase, none by default.";
      };
    };
  };
in {
  options.psychonaut.tgs = {
    instances = mkOption {
      type = types.listOf (types.submodule instance);
      default = [];
      description = "The TGS instances, created in the panel. The first is the main one.";
    };
    main = mkOption {
      # The instance as merged, with the fields other modules add. Not the instances' own type
      # because it would evaluate it again and apply their config twice (lists doubled).
      type = types.raw;
      default =
        if cfg.instances == []
        then throw "psychonaut.tgs.main is read, but psychonaut.tgs.instances is empty"
        else builtins.head cfg.instances;
      defaultText = lib.literalExpression "builtins.head config.psychonaut.tgs.instances";
      readOnly = true;
      description = "The main instance: its data on the CDN, the API's game database, the website's /connect.";
    };
    databases = mkOption {
      type = types.listOf types.str;
      default = builtins.filter (database: database != "") (map (instance: instance.database.name) cfg.instances);
      defaultText = lib.literalMD "the instances' non-empty `database.name`";
      readOnly = true;
      description = "The games' databases.";
    };
  };

  config.assertions = [
    {
      assertion = duplicates (map (instance: instance.name) cfg.instances) == [];
      message = "TGS instance names must be unique: ${toString (duplicates (map (instance: instance.name) cfg.instances))}";
    }
    {
      assertion = lib.all (instance: instance.database.password == null || instance.database.name != "") cfg.instances;
      message = "A TGS instance with a database.password needs a database.name";
    }
    (let
      # One password per user, the last one would win
      users = map (instance: instance.database.user) (builtins.filter (instance: instance.database.password != null) cfg.instances);
    in {
      assertion = duplicates users == [];
      message = "TGS instances' database users must be unique: ${toString (duplicates users)}";
    })
    {
      assertion = duplicates (map (instance: instance.port) cfg.instances) == [];
      message = "TGS instance ports must be unique: ${toString (duplicates (map (instance: instance.port) cfg.instances))}";
    }
  ];
}
