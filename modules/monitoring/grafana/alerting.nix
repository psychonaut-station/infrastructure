# Grafana alerts, sent to a Discord channel. The rules on the host itself are here,
# modules add their own with lib/alert-rules.nix.
{
  config,
  globals,
  ...
}: let
  inherit (import ../../../lib/alert-rules.nix) group rule;
  user = config.systemd.services.grafana.serviceConfig.User;

  # A pool's free share, its datasets share the free space, the size is their use plus that.
  zfs = metric: ''label_replace(${metric}{fstype="zfs"}, "zpool", "$1", "device", "([^/]+).*")'';
  zfs-free = "min by (zpool) (${zfs "node_filesystem_avail_bytes"})";
  zfs-used = "sum by (zpool) (${zfs "node_filesystem_size_bytes"} - ${zfs "node_filesystem_avail_bytes"})";
in {
  age.secrets.grafana-discord-webhook = {
    file = globals.secrets "grafana-discord-webhook.age";
    owner = user;
  };

  systemd.services.grafana.restartTriggers = [config.age.secrets.grafana-discord-webhook.file];

  services.grafana.provision.alerting = {
    contactPoints.settings.contactPoints = [
      {
        orgId = 1;
        name = "Discord";
        receivers = [
          {
            uid = "discord";
            type = "discord";
            settings = {
              # Not in the provisioning docs, but works (tested on Grafana 13). Grafana
              # won't start if this is empty.
              url = "$__file{${config.age.secrets.grafana-discord-webhook.path}}";
              # Says which host it comes from. Provisioning expands `$` here, write `$$`.
              title = ''${config.networking.hostName}: {{ template "default.title" . }}'';
            };
          }
        ];
      }
    ];

    # Everything goes to Discord. A problem that stays is repeated twice a day.
    policies.settings.policies = [
      {
        orgId = 1;
        receiver = "Discord";
        group_by = ["grafana_folder" "alertname"];
        repeat_interval = "12h";
      }
    ];

    rules.settings.groups = [
      (group "host" [
        (rule {
          uid = "failed-unit";
          title = "Failed unit";
          # Also a failed backup (restic-backups-local, mysql-backup)
          expr = ''node_systemd_unit_state{state="failed"} == 1'';
          above = 0;
          # Short-lived units can be failed for a moment and then go away (podman's
          # healthchecks while a container starts). A real failure stays.
          for = "5m";
          summary = "Fires when a systemd unit fails";
          description = "{{ $labels.name }} failed. Logs: `journalctl -u {{ $labels.name }}`";
        })
        (rule {
          uid = "service-restarted";
          title = "Service restarted";
          # Restart= only, a manual restart doesn't count. A service that keeps crashing
          # and coming back never shows up as failed. A service that exits on reload counts
          # too, which is why deploys restart TGS (modules/tgs).
          expr = "increase(node_systemd_service_restart_total[15m])";
          above = 0;
          summary = "Fires when a service exits and systemd restarts it";
          description = "{{ $labels.name }} exited and systemd restarted it. Logs: `journalctl -u {{ $labels.name }}`";
        })
        (rule {
          uid = "oom-kill";
          title = "Out of memory";
          # Also a container over its --memory limit
          expr = "increase(node_vmstat_oom_kill[15m])";
          above = 0;
          summary = "Fires when the kernel kills a process for lack of memory";
          description = "The kernel killed a process for lack of memory. Which one: `journalctl -k -g oom-kill`";
        })
        (rule {
          uid = "zpool-state";
          title = "ZFS pool unhealthy";
          expr = ''node_zfs_zpool_state{state!="online"}'';
          above = 0;
          summary = "Fires when a ZFS pool is not online";
          description = "ZFS pool {{ $labels.zpool }} is {{ $labels.state }}. Details: `zpool status -v`";
        })
        (rule {
          uid = "zpool-space";
          title = "ZFS pool filling up";
          # ZFS slows down when it is nearly full
          expr = "${zfs-free} / (${zfs-used} + ${zfs-free})";
          below = 0.15;
          for = "15m";
          summary = "Fires when a ZFS pool is nearly full";
          description = "ZFS pool {{ $labels.zpool }} has {{ humanizePercentage $values.A.Value }} free. Usage: `zfs list`";
        })
        (rule {
          uid = "disk-space";
          title = "Disk filling up";
          # /boot. ZFS datasets are in zpool-space.
          expr = ''node_filesystem_avail_bytes{fstype!="zfs"} / node_filesystem_size_bytes{fstype!="zfs"}'';
          below = 0.15;
          for = "15m";
          summary = "Fires when a filesystem outside ZFS is nearly full";
          description = "{{ $labels.mountpoint }} has {{ humanizePercentage $values.A.Value }} free";
        })
        (rule {
          uid = "target-down";
          title = "Metrics missing";
          # Rules over this target's metrics can't fire meanwhile
          expr = "up";
          below = 1;
          for = "5m";
          summary = "Fires when Prometheus can't scrape a target";
          description = "Prometheus can't scrape {{ $labels.job }} ({{ $labels.instance }})";
        })
        (rule {
          uid = "collector-failed";
          title = "Collector failed";
          # The collectors the rules above read. Their metrics would just be missing, which
          # counts as OK. Others fail for missing hardware (nfs, nvme on a VPS).
          expr = ''node_scrape_collector_success{collector=~"filesystem|systemd|vmstat|zfs"}'';
          below = 1;
          for = "5m";
          summary = "Fires when a node_exporter collector the alerts read fails";
          description = "node_exporter's {{ $labels.collector }} collector fails. Logs: `journalctl -u prometheus-node-exporter`";
        })
      ])
    ];
    # Removed rules, which Grafana would keep otherwise
    rules.settings.deleteRules = [{uid = "restart-loop";}];
  };
}
