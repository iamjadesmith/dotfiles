# Daily encrypted copy of Hermes on Sorserver, outside the house.
# Restore steps: README.md, "Off-site recovery".
{
  config,
  pkgs,
  ...
}:
let
  home = "/home/jade";
  staging = "/var/lib/hermes-offsite";
  sorserver = "100.71.178.10";
  knownHosts = pkgs.writeText "hermes-offsite-known-hosts" ''
    ${sorserver} ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIC6q9E4nANkOB9y8A3NwPZ2b+1YqLgvIBeK6OwpOSpvX
  '';
  # Rebuildable data, relative to the home directory.
  skipped = [
    ".cache"
    ".npm"
    ".rustup"
    ".codex/.tmp"
    ".codex/cache"
    ".hermes/.disk_reserve"
    ".hermes/backups/debian-tools-20261225"
    ".hermes/cache"
    ".local/share/claude"
    ".local/share/nvim"
    ".local/share/zinit"
    "projects/app-lab/node_modules"
    "projects/app-lab/phase2b/.global-cache"
    "projects/app-lab/phase2b/registry"
  ];
  skippedFile = pkgs.writeText "hermes-offsite-skipped" (builtins.toJSON skipped);
  secret = {
    sopsFile = ../../secrets/hermes/offsite.yaml;
    mode = "0400";
  };
in
{
  sops.secrets.hermes-offsite-passphrase = secret // {
    key = "passphrase";
  };
  sops.secrets.hermes-offsite-ssh-key = secret // {
    key = "ssh_key";
  };

  systemd.tmpfiles.rules = [ "d ${staging} 0700 jade users -" ];

  services.borgbackup.jobs.offsite = {
    repo = "borg-hermes@${sorserver}:.";
    archiveBaseName = "hermes";
    paths = [
      home
      staging
      # The host key decrypts the recovery seed.
      "/etc/ssh"
      "/var/lib/tailscale"
    ];
    exclude = map (path: "pp:${home}/${path}") skipped;
    # Written by the staging step: databases already copied consistently.
    extraCreateArgs = "--stats --exclude-from ${staging}/exclude";
    encryption = {
      mode = "repokey-blake2";
      passCommand = "cat ${config.sops.secrets.hermes-offsite-passphrase.path}";
    };
    environment.BORG_RSH = "ssh -i ${config.sops.secrets.hermes-offsite-ssh-key.path} -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=20 -o StrictHostKeyChecking=yes -o UserKnownHostsFile=${knownHosts}";
    compression = "zstd,6";
    startAt = "*-*-* 04:30:00";
    persistentTimer = true;
    readWritePaths = [ staging ];
    prune.keep = {
      daily = 7;
      weekly = 4;
      monthly = 6;
    };
    preHook = ''
      ${pkgs.util-linux}/bin/runuser -u jade -- ${pkgs.python3}/bin/python3 -I ${./offsite_sqlite.py} ${home} ${staging} ${skippedFile}
    '';
    postHook = ''
      ${pkgs.coreutils}/bin/rm -rf ${staging}/sqlite ${staging}/exclude
    '';
  };

  systemd.services.borgbackup-job-offsite = {
    # A clone without the live marker must not write to the production repository.
    unitConfig.ConditionPathExists = "/etc/hermes-live";
    # The upstream unit is Type=simple, which would report success to Uptime Kuma
    # as soon as the backup starts instead of when it finishes.
    serviceConfig.Type = "oneshot";
  };

  dotfiles.kumaPush.units = [ "borgbackup-job-offsite" ];
}
