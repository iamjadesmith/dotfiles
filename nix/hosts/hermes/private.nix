{ pkgs, ... }:
{
  # Ciphertext is provisioned separately before activation, never via the Nix store.
  sops = {
    validateSopsFiles = false;
    age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ];
    gnupg.sshKeyPaths = [ ];
    secrets.hermes-seed = {
      sopsFile = "/home/jade/.local/state/hermes-private/seed.yaml";
      key = "seed";
      owner = "jade";
      mode = "0400";
    };
  };
  systemd.services.hermes-seed-audit = {
    description = "Check the private Hermes recovery baseline for drift";
    unitConfig.ConditionPathExists = "/etc/hermes-live";
    serviceConfig = {
      Type = "oneshot";
      User = "jade";
      ExecStart = "/run/current-system/sw/bin/hermes-seed audit";
      NoNewPrivileges = true;
      ProtectSystem = "strict";
      ProtectHome = "read-only";
      PrivateNetwork = true;
      UMask = "0077";
    };
  };
  systemd.timers.hermes-seed-audit = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "*-*-* 04:15:00";
      Persistent = true;
    };
  };
  environment.systemPackages = [
    (pkgs.writeShellScriptBin "hermes-seed" ''
      set -eu
      case "''${1:-audit}" in
        audit|rehearse|install) ;;
        *) echo 'Expected audit, rehearse or install' >&2; exit 2;;
      esac
      test "$(id -un)" = jade
      exec /run/current-system/sw/bin/hermes-python ${./seed.py} "''${1:-audit}" < /run/secrets/hermes-seed
    '')
  ];
}
