{
  homeDirectory,
  lib,
  pkgs,
  ...
}:

# The mini bridges the iCloud Obsidian vault to mjolnir and Hermes; see nix/README.md.
let
  vaultPath = "${homeDirectory}/Library/Mobile Documents/iCloud~md~obsidian/Documents/Obsidian";
  # Device IDs are public identifiers, not secrets.
  mjolnirDeviceId = "OQBJVRX-2UX22UU-MXP6IAN-RR2IF7K-UKVCNCC-HAI226B-GR2K4FP-GP4AYQ7";
in
{
  services.syncthing = {
    enable = true;
    overrideDevices = true;
    overrideFolders = true;

    settings = {
      # Tailscale carries all traffic. `mjolnir` resolves to the LAN address on
      # the mini and MagicDNS names do not resolve, so use the tailnet IP.
      devices.hermes = {
        id = "UDTDJJ3-5LU5A7M-A2G64W5-GLNXKPX-UNDL32G-XQFSWQL-R6O6OJX-6AO4MAD";
        addresses = [ "tcp://100.111.128.15:22000" ];
      };
      devices.mjolnir = {
        id = mjolnirDeviceId;
        addresses = [ "tcp://100.75.221.122:22000" ];
      };

      folders.obsidian-vault = {
        label = "Obsidian";
        path = vaultPath;
        type = "sendreceive";
        fsWatcherEnabled = true;
        devices = [
          "mjolnir"
          "hermes"
        ];
      };

      options = {
        globalAnnounceEnabled = false;
        relaysEnabled = false;
        natEnabled = false;
        urAccepted = -1;
      };
    };
  };

  # macOS only lets a launchd job read iCloud Drive after a Full Disk Access
  # grant, and a Nix binary's grant is lost whenever its hash changes. The
  # notarized Syncthing.app (Homebrew cask) keeps its grant across updates, so
  # it runs Syncthing and Home Manager only applies the settings above.
  launchd.agents.syncthing.enable = lib.mkForce false;

  # Syncthing never syncs .stignore. Write a real file, not a store symlink,
  # because iCloud would sync the symlink. Failure here is non-fatal because
  # activation over SSH has no access to iCloud Drive.
  home.activation.obsidianStignore = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    target="${vaultPath}/.stignore"
    if [[ -d "${vaultPath}" ]] && ! ${pkgs.diffutils}/bin/cmp -s ${./obsidian.stignore} "$target" 2>/dev/null; then
      run install -m 644 ${./obsidian.stignore} "$target" \
        || echo "warning: could not write $target" >&2
    fi
  '';
}
