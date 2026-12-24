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
