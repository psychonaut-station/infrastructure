# The TGS instances of this host, set in systems/<host>. Imported by the modules that read
# them, so they work without TGS too. Modules add their own fields by declaring
# psychonaut.tgs.instances again with a submodule (the API: title, connection address).
{
  config,
  options,
  lib,
  ...
}: let
  cfg = config.psychonaut.tgs;
  inherit (lib) mkOption types;

  # Values listed more than once
  duplicates = values: lib.unique (builtins.filter (value: lib.count (v: v == value) values > 1) values);

  instance.options = {
    name = mkOption {
      type = types.str;
      description = "The instance's directory under instances-path.";
    };
    port = mkOption {
      type = types.port;
      description = "DreamDaemon's port, must match the instance's setting.";
    };
    database = mkOption {
      type = types.str;
      default = "";
      description = "The game's own database, created empty (its schema comes from the codebase). Empty for none.";
    };
    event-scripts = mkOption {
      type = types.listOf types.str;
      default = [];
      description = "Our event scripts it runs (modules/tgs/event-scripts.nix), by file name. They depend on the codebase, none by default.";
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
      # With the fields other modules add
      type = options.psychonaut.tgs.instances.type.nestedTypes.elemType;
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
      default = builtins.filter (database: database != "") (map (instance: instance.database) cfg.instances);
      defaultText = lib.literalMD "the instances' non-empty `database`";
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
      assertion = duplicates (map (instance: instance.port) cfg.instances) == [];
      message = "TGS instance ports must be unique: ${toString (duplicates (map (instance: instance.port) cfg.instances))}";
    }
  ];
}
