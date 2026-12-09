# The DNS records a host keeps in Cloudflare (default.nix), declared by the modules that need them.
# Apart from the service, so a module can declare its records on a host without it.
{lib, ...}: {
  options.psychonaut.dns.records = lib.mkOption {
    type = lib.types.attrsOf (lib.types.submodule {
      options = {
        type = lib.mkOption {
          type = lib.types.enum ["A" "AAAA" "CNAME"];
        };
        content = lib.mkOption {
          type = lib.types.str;
          description = "The address, or the name a CNAME points to.";
        };
        proxied = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Through Cloudflare's proxy (orange cloud).";
        };
      };
    });
    default = {};
    description = ''
      This host's records, by full name. Each name's A, AAAA and CNAME records in the zone
      become the one given here, a record removed here is deleted.
    '';
  };
}
