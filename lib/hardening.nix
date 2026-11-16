# Base systemd sandboxing for services. A function a service calls for its
# serviceConfig with its own exceptions, which replace the base's keys.
# mkForce where its NixOS module already sets a key.
exceptions:
{
  # No gaining privileges through setuid/setgid binaries or file capabilities
  NoNewPrivileges = true;
  # Its own empty /tmp and /var/tmp, deleted when the service stops
  PrivateTmp = true;
  # A minimal /dev (null, zero, random, tty...), no disks or other hardware
  PrivateDevices = true;
  # Its own user namespace, only its user and root are mapped, and capabilities count
  # only inside it. Off for a service that needs a capability on the host.
  PrivateUsers = true;
  # Everything read-only except StateDirectory, LogsDirectory and ReadWritePaths
  ProtectSystem = "strict";
  # /home, /root and /run/user are inaccessible
  ProtectHome = true;
  # /proc/sys and /sys read-only, no sysctl changes
  ProtectKernelTunables = true;
  # No loading or unloading kernel modules
  ProtectKernelModules = true;
  # No reading or writing the kernel log (dmesg)
  ProtectKernelLogs = true;
  # The cgroup tree (/sys/fs/cgroup) read-only
  ProtectControlGroups = true;
  # No setting the system or hardware clock
  ProtectClock = true;
  # No changing the hostname
  ProtectHostname = true;
  # Other users' processes are hidden in /proc
  ProtectProc = "invisible";
  # /proc shows processes only, not /proc/sys, /proc/meminfo and other kernel info
  ProcSubset = "pid";
  # No creating namespaces (what containers are built from), a common path for kernel
  # exploits. Per service, Nix builds on the host need them.
  RestrictNamespaces = true;
  # No realtime scheduling, which could starve the rest of the host
  RestrictRealtime = true;
  # No creating setuid/setgid files
  RestrictSUIDSGID = true;
  # No changing the execution domain (personality), an old exploit aid
  LockPersonality = true;
  # No memory both writable and executable. Breaks JITs (.NET, JavaScript).
  MemoryDenyWriteExecute = true;
  # Only the host's own system call ABI (x86-64), no 32-bit calls
  SystemCallArchitectures = "native";
  # Only the calls a typical service needs, minus privileged ones (mount, reboot,
  # swap...) and resource tuning (setpriority, setrlimit...)
  SystemCallFilter = ["@system-service" "~@privileged @resources"];
  # A blocked call fails instead of killing the process
  SystemCallErrorNumber = "EPERM";
  # Only IPv4, IPv6 and Unix sockets; no netlink, raw packets, bluetooth...
  RestrictAddressFamilies = ["AF_INET" "AF_INET6" "AF_UNIX"];
  # No capabilities, not even through setuid binaries. "" also clears what a package's
  # own unit file grants.
  CapabilityBoundingSet = "";
  # None handed to the process either
  AmbientCapabilities = "";
  # New files are readable by the service's own user only
  UMask = "0077";
}
// exceptions
