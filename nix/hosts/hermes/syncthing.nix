{ pkgs, ... }:

# The mini bridges iCloud. Both Linux peers retain previous versions.
let
  vaultPath = "/home/jade/obsidian";
  # Device IDs are public identifiers, not secrets.
  macMiniDeviceId = "SRVB7PN-ERJPZ4B-D22OAQZ-AMBJLO5-TP3KHSC-2C4SYPQ-7GKRAPF-OQALAQ6";
in
{
  services.syncthing = {
    enable = true;
    openDefaultPorts = false;
    user = "jade";
    group = "users";
    dataDir = "/home/jade";
    configDir = "/home/jade/.config/syncthing";
    overrideDevices = true;
    overrideFolders = true;

    settings = {
      devices.mjolnir = {
        id = "OQBJVRX-2UX22UU-MXP6IAN-RR2IF7K-UKVCNCC-HAI226B-GR2K4FP-GP4AYQ7";
        addresses = [ "tcp://100.75.221.122:22000" ];
      };
      devices.mac-mini = {
        id = macMiniDeviceId;
        addresses = [ "tcp://100.75.167.33:22000" ];
      };

      # The folder ID must match nix/home/syncthing.nix.
      folders.obsidian-vault = {
        label = "Obsidian";
        path = vaultPath;
        type = "sendreceive";
        fsWatcherEnabled = true;
        devices = [
          "mac-mini"
          "mjolnir"
        ];
        versioning = {
          type = "staggered";
          params = {
            cleanInterval = "3600";
            maxAge = toString (30 * 24 * 60 * 60);
          };
        };
      };

      options = {
        listenAddresses = [ "tcp://0.0.0.0:22000" ];
        localAnnounceEnabled = false;
        globalAnnounceEnabled = false;
        relaysEnabled = false;
        natEnabled = false;
        urAccepted = -1;
      };
    };
  };

  # Sync traffic only arrives over Tailscale; the LAN port stays closed.
  networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ 22000 ];

  systemd.tmpfiles.rules = [ "d ${vaultPath} 0700 jade users -" ];

  # Syncthing never syncs .stignore, so each side installs its own copy.
  systemd.services.syncthing.preStart = ''
    ${pkgs.coreutils}/bin/install -m 644 ${../../home/obsidian.stignore} ${vaultPath}/.stignore
  '';
}
