{
  lib,
  pkgs,
  modulesPath,
  ...
}:
{
  imports = [
    (modulesPath + "/profiles/qemu-guest.nix")
    ./services.nix
    ./syncthing.nix
    ./offsite.nix
    ./private.nix
  ];
  dotfiles.server = {
    enable = true;
    firewall.enable = true;
  };
  dotfiles.jade = {
    enable = true;
    extraGroups = [ "wheel" ];
    authorizedKeys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIN6MCnmxn47X/aP9pQxNmHc2I6kkZqh5R+J4KdcJUhZI jade@mini"
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDZ5aNpSeVxB5GzWYHlsR0zPCvQzVJIC48ViFxJSmsJ+ jade@mjolnir"
    ];
  };
  users.users.jade.linger = true;
  services.qemuGuest.enable = true;
  # Keep using key-based OpenSSH over the tailnet.
  services.tailscale.enable = true;
  services.openssh.settings.KbdInteractiveAuthentication = false;
  services.avahi = {
    enable = true;
    openFirewall = false;
    settings.publish.disable-publishing = true;
  };
  networking.hosts."10.3.0.2" = [ "mjolnir.local" ];
  boot.loader.efi.canTouchEfiVariables = lib.mkForce false;
  boot.loader.systemd-boot.configurationLimit = 8;
  boot.kernelParams = [
    "console=tty0"
    "console=ttyS0,115200"
  ];
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 14d";
  };
  environment.systemPackages = with pkgs; [
    git
    rsync
    jq
    tmux
    zstd
    sqlite
    ripgrep
    curl
    sops
    age
  ];
  # Existing private news scripts invoke curl by absolute path.
  systemd.tmpfiles.rules = [ "L+ /usr/bin/curl - - - - ${pkgs.curl}/bin/curl" ];
  system.stateVersion = "26.05";
}
