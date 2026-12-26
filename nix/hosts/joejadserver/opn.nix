{ config, pkgs, ... }:
let
  failure = [ "opnsense-alert@%n.service" ];
  borgEnv = {
    BORG_RSH = "ssh -i /var/lib/borg/.ssh/id_ed25519 -o StrictHostKeyChecking=yes -o UserKnownHostsFile=/var/lib/borg/.ssh/known_hosts -o BatchMode=yes -o ConnectTimeout=20";
    BORG_PASSCOMMAND = "cat ${config.sops.secrets.borgbackup_passphrase.path}";
    BORG_REPO = "borg@sorserver:/var/lib/borg/opnsense";
  };
  timer = OnCalendar: {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      inherit OnCalendar;
      Persistent = true;
    };
  };
in
{
  sops.secrets.opnsense-api = {
    sopsFile = ../../secrets/joejadserver/opnsense.yaml;
    mode = "0400";
  };
  systemd.timers.opnsense-backup = timer "hourly";
  systemd.services.opnsense-backup = {
    onFailure = failure;
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    path = [ pkgs.age ];
    serviceConfig = {
      Type = "oneshot";
      TimeoutStartSec = "2min";
      StateDirectory = "opnsense-backup";
      StateDirectoryMode = "0700";
      UMask = "0077";
      LoadCredential = "api:${config.sops.secrets.opnsense-api.path}";
      ExecStart = "${pkgs.python3}/bin/python3 ${./opn.py}";
      ProtectSystem = "strict";
      PrivateTmp = true;
      ProtectHome = true;
      NoNewPrivileges = true;
      LimitCORE = 0;
    };
  };
  systemd.timers.opnsense-offsite = timer "*-*-* 02:15:00";
  systemd.services.opnsense-offsite = {
    onFailure = failure;
    requires = [ "opnsense-backup.service" ];
    after = [ "opnsense-backup.service" ];
    environment = borgEnv // {
      HOME = "/root";
    };
    path = with pkgs; [
      borgbackup
      openssh
      coreutils
    ];
    serviceConfig = {
      Type = "oneshot";
      TimeoutStartSec = "25min";
      UMask = "0077";
      WorkingDirectory = "/var/lib/opnsense-backup";
    };
    script = ''
      set -euo pipefail
      borg create --compression zstd,6 ::opnsense-{utcnow} ./*.age
      borg prune --glob-archives 'opnsense-*' --keep-daily 30 --keep-weekly 12 --keep-monthly 12 --keep-yearly 3
      borg compact
    '';
  };
  systemd.services."opnsense-alert@" = {
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${pkgs.util-linux}/bin/wall Backup failure on JoeJadServer: %i";
    };
  };
  environment.systemPackages = [
    (pkgs.writeShellScriptBin "opnsense-borg" ''
      export BORG_RSH='${borgEnv.BORG_RSH}' BORG_PASSCOMMAND='${borgEnv.BORG_PASSCOMMAND}' BORG_REPO='${borgEnv.BORG_REPO}'
      exec ${pkgs.borgbackup}/bin/borg "$@"
    '')
  ];
}
