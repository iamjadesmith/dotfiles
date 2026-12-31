# Receives the encrypted Hermes backup. Sorserver never holds its passphrase.
{ pkgs, ... }:
let
  base = "/var/lib/hermes-backup";
  repo = "${base}/repo";
  snapshots = "${base}/snapshots";
  user = "borg-hermes";
  btrfs = "${pkgs.btrfs-progs}/bin/btrfs";
in
{
  # Separate account, limited to this one repository by a forced command.
  services.borgbackup.repos.hermes = {
    path = repo;
    inherit user;
    group = user;
    quota = "50G";
    authorizedKeys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPPZicbk5iXWfvso8NsphEzPd8yOZvTBGjZPBCw6pbak borg@hermes"
    ];
  };

  systemd.services.hermes-offsite-subvolume = {
    description = "Create the Hermes backup subvolume";
    requiredBy = [ "borgbackup-repo-hermes.service" ];
    before = [ "borgbackup-repo-hermes.service" ];
    unitConfig.RequiresMountsFor = [ base ];
    serviceConfig.Type = "oneshot";
    script = ''
      install -d -m 0755 ${base}
      install -d -m 0700 ${snapshots}
      test -e ${repo} || ${btrfs} subvolume create ${repo}
      ${btrfs} subvolume show ${repo} > /dev/null
      chmod 0700 ${repo}
    '';
  };

  # Hermes prunes its own archives, so it can also delete them. These read-only
  # snapshots belong to root, out of reach of the Hermes key.
  systemd.services.hermes-offsite-snapshot = {
    description = "Check and snapshot the Hermes backup repository";
    path = [ pkgs.borgbackup ];
    serviceConfig.Type = "oneshot";
    script = ''
      set -euo pipefail
      if [[ ! -e ${repo}/config ]]; then
        echo "No Hermes backup has arrived" >&2
        exit 1
      fi
      if [[ -z "$(find ${repo}/data -type f -mmin -${toString (26 * 60)} -print -quit)" ]]; then
        echo "The newest Hermes backup is over 26 hours old" >&2
        exit 1
      fi
      # Checksums only; reading the archives would need the passphrase.
      ${pkgs.util-linux}/bin/runuser -u ${user} -- env BORG_BASE_DIR=/tmp \
        borg check --repository-only --lock-wait 600 ${repo}
      ${btrfs} subvolume snapshot -r ${repo} "${snapshots}/$(date +%Y%m%dT%H%M%S)"
      # Reached only after a good check, so bad days never push out old copies.
      ls -1 ${snapshots} | sort | head -n -14 | while read -r old; do
        ${btrfs} subvolume delete "${snapshots}/$old"
      done
    '';
    serviceConfig.PrivateTmp = true;
  };
  systemd.timers.hermes-offsite-snapshot = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "*-*-* 06:00:00";
      Persistent = true;
    };
  };

  dotfiles.kumaPush.units = [ "hermes-offsite-snapshot" ];
}
