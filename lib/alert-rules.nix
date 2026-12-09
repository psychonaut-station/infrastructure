# Helpers for Grafana alert rules written in Nix, over the Prometheus data source of
# modules/monitoring/grafana. Not a module, modules import it for rules of their own:
#   services.grafana.provision.alerting.rules.settings.groups = [(group "name" [(rule {...})])];
# A rule removed from the repo stays in Grafana until its uid is listed in
# services.grafana.provision.alerting.rules.settings.deleteRules.
{
  # Grafana evaluates a group's rules together
  group = name: rules: {
    inherit name rules;
    folder = "Alerts";
    interval = "1m";
  };

  # Fires for each series of `expr` above `above` or below `below` for `for`, each with
  # its own labels. `summary` and `description` may use Grafana's templating: {{ $labels.name }},
  # {{ $values.A }}.
  rule = {
    uid,
    title,
    expr,
    above ? null,
    below ? null,
    # Long enough that a Prometheus restart on deploy doesn't fire
    for ? "2m",
    summary,
    description,
  }:
    assert (above == null) != (below == null); {
      inherit uid title for;
      condition = "B";
      data = [
        {
          refId = "A";
          datasourceUid = "prometheus";
          relativeTimeRange = {
            from = 600;
            to = 0;
          };
          model = {
            refId = "A";
            inherit expr;
            instant = true;
          };
        }
        {
          refId = "B";
          datasourceUid = "__expr__";
          model = {
            refId = "B";
            type = "threshold";
            expression = "A";
            conditions = [
              {
                evaluator =
                  if above != null
                  then {
                    type = "gt";
                    params = [above];
                  }
                  else {
                    type = "lt";
                    params = [below];
                  };
              }
            ];
          };
        }
      ];
      # Missing metrics have their own alerts (Metrics missing, Collector failed)
      noDataState = "OK";
      execErrState = "Error";
      annotations = {inherit summary description;};
    };
}
