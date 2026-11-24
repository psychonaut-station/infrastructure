# What every backup leaves out of the wiki's uploads. Imported by the wiki module and by the
# backup (modules/backup/common.nix), so the rules stay when the wiki is removed but its files
# are not. uploadsDir is nixpkgs' option, defined whether MediaWiki runs or not.
{
  config,
  lib,
  globals,
  ...
}: let
  uploads = config.services.mediawiki.uploadsDir;
in {
  imports = [../../backup/options.nix];

  # Thumbnails are made again on demand, temp holds unfinished uploads, lockdir holds empty lock files
  psychonaut.backup.exclude = lib.optionals (uploads != null) (
    map (dir: "${globals.persist.system}${uploads}/${dir}") ["thumb" "temp" "lockdir"]
  );
}
