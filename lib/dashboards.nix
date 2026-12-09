# Helpers for Grafana dashboards written in Nix: panels that query the Prometheus data source of
# modules/monitoring/grafana. Modules import this for dashboards of their own.
let
  inherit (builtins) elemAt genList head length listToAttrs tail;
  indexed = f: list: genList (i: f i (elemAt list i)) (length list);

  # The data source provisioned in modules/monitoring/grafana
  datasource = {
    type = "prometheus";
    uid = "prometheus";
  };

  # queries: [{expr; legend;}]
  targets = indexed (i: q: {
    inherit datasource;
    refId = elemAt ["A" "B" "C" "D"] i;
    inherit (q) expr;
    legendFormat = q.legend;
  });

  # Shows values as text in a color, e.g. a status code: [{value; text; color;}]
  withMappings = mappings:
    if mappings == []
    then {}
    else {
      mappings = [
        {
          type = "value";
          options = listToAttrs (map (m: {
              name = toString m.value;
              value = {inherit (m) text color;};
            })
            mappings);
        }
      ];
    };
in {
  timeseries = {
    title,
    description ? "",
    unit,
    # Set by line, or given by hand
    gridPos ? {},
    queries,
    stack ? false,
  }: {
    type = "timeseries";
    inherit title description datasource gridPos;
    targets = targets queries;
    fieldConfig = {
      defaults = {
        inherit unit;
        custom = {
          fillOpacity =
            if stack
            then 30
            else 10;
          stacking = {
            mode =
              if stack
              then "normal"
              else "none";
            group = "A";
          };
          showPoints = "never";
        };
      };
      overrides = [];
    };
    options = {
      legend = {
        displayMode = "list";
        placement = "bottom";
        showLegend = true;
      };
      tooltip = {
        mode = "multi";
        sort = "desc";
      };
    };
  };

  stat = {
    title,
    description ? "",
    unit,
    # Set by line, or given by hand
    gridPos ? {},
    queries,
    steps,
    # Shown when the query returns nothing
    noValue ? "No data",
    textMode ? "auto",
    # "background" fills the tile, "value" only colors the number
    colorMode ? "background",
    # "percentage" places the steps between min and max (by default those of all
    # values in the panel)
    thresholdsMode ? "absolute",
    min ? null,
    mappings ? [],
    overrides ? [],
  }: {
    type = "stat";
    inherit title description datasource gridPos;
    targets = targets queries;
    fieldConfig = {
      defaults =
        {
          inherit unit noValue;
          color.mode = "thresholds";
          thresholds = {
            mode = thresholdsMode;
            inherit steps;
          };
        }
        // withMappings mappings
        // (
          if min == null
          then {}
          else {inherit min;}
        );
      inherit overrides;
    };
    options = {
      reduceOptions = {
        calcs = ["lastNotNull"];
        fields = "";
        values = false;
      };
      graphMode = "none";
      inherit colorMode textMode;
    };
  };

  # A state over time, one row per series, colored by the mappings
  stateTimeline = {
    title,
    description ? "",
    gridPos ? {},
    queries,
    mappings,
  }: {
    type = "state-timeline";
    inherit title description datasource gridPos;
    targets = targets queries;
    fieldConfig = {
      defaults =
        {
          color.mode = "thresholds";
          thresholds = {
            mode = "absolute";
            steps = [
              {
                color = "text";
                value = null;
              }
            ];
          };
        }
        // withMappings mappings;
      overrides = [];
    };
    options = {
      showValue = "never";
      mergeValues = true;
      legend.showLegend = false;
      tooltip.mode = "single";
    };
  };

  # Panels side by side, left to right: [{w; panel;}], all at y and h high
  line = y: h: let
    place = x: ps:
      if ps == []
      then []
      else let
        p = head ps;
      in
        [
          (p.panel
            // {
              gridPos = {
                inherit x y h;
                inherit (p) w;
              };
            })
        ]
        ++ place (x + p.w) (tail ps);
  in
    place 0;

  # A section header across the dashboard, above the panels that follow it
  row = {
    title,
    y,
  }: {
    type = "row";
    inherit title;
    collapsed = false;
    gridPos = {
      x = 0;
      inherit y;
      w = 24;
      h = 1;
    };
    panels = [];
  };

  # The last 24 hours, refreshed every minute. Panels get their ids here.
  dashboard = {
    uid,
    title,
    tags,
    panels,
  }: {
    inherit uid title tags;
    schemaVersion = 39;
    editable = true;
    refresh = "1m";
    time = {
      from = "now-24h";
      to = "now";
    };
    panels = indexed (i: panel: panel // {id = i + 1;}) panels;
  };
}
