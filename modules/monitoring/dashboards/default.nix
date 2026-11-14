# The dashboards Grafana provisions, as one directory of JSON files.
# Not a NixOS module, ../grafana.nix calls it with callPackage.
{
  fetchurl,
  linkFarm,
  writeText,
}:
linkFarm "grafana-dashboards" [
  {
    name = "node-exporter-full.json";
    # grafana.com/grafana/dashboards/1860. It picks the default Prometheus data source
    # on its own (a datasource variable, no import inputs), so it is served as is.
    path = fetchurl {
      name = "node-exporter-full.json";
      url = "https://grafana.com/api/dashboards/1860/revisions/46/download";
      hash = "sha256-5Y3cXcU11MkB+U2pZIvD49Wue2946Y4YW86LKJlhzqM=";
    };
  }
  {
    name = "overview.json";
    path = writeText "overview.json" (builtins.toJSON (import ./overview.nix));
  }
]
