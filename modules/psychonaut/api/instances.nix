# The instances' fields for the API's servers, merged into the ones modules/tgs/options.nix
# declares. A host without the API can't set them.
{
  lib,
  globals,
  ...
}: {
  imports = [../../tgs/options.nix];

  options.psychonaut.tgs.instances = lib.mkOption {
    type = lib.types.listOf (lib.types.submodule ({config, ...}: {
      options = {
        title = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = "The server's name. null leaves the instance out of the API's servers.";
        };
        connection-address = lib.mkOption {
          type = lib.types.str;
          default = "play.${globals.website.domain}:${toString config.port}";
          defaultText = lib.literalExpression ''"play.''${globals.website.domain}:''${toString port}"'';
          description = "Where players connect, as the API reports it.";
        };
        error-message = lib.mkOption {
          type = lib.types.str;
          default = "Rebooting";
          description = "What the API reports while the game doesn't answer.";
        };
      };
    }));
  };
}
