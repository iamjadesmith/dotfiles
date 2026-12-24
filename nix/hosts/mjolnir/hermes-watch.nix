{ pkgs, ... }:
{
  # Keep the optional Kuma token outside the store and the service environment.
  systemd.tmpfiles.rules = [ "d /var/lib/hermes-watch 0700 root root -" ];
  systemd.services.hermes-watch = {
    description = "Check Hermes, Huginn and encrypted PBS backups from Mjolnir";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    path = [ pkgs.openssh ];
    serviceConfig = {
      User = "jade";
      Type = "oneshot";
      ExecStart = "${pkgs.python3}/bin/python3 ${./hermes-watch.py}";
      LoadCredential = "monitor:/var/lib/hermes-watch";
      TimeoutStartSec = 50;
      NoNewPrivileges = true;
      PrivateTmp = true;
      ProtectSystem = "strict";
      ProtectHome = "read-only";
    };
  };
  systemd.timers.hermes-watch = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "2min";
      OnUnitInactiveSec = "2min";
      AccuracySec = "5s";
    };
  };
}
