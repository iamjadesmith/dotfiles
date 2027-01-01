{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.dotfiles.buildAhead;
  name = "build-ahead";
  retry = pkgs.writeShellScriptBin "nix-build-retry" ''
    export PATH=${lib.makeBinPath [ config.nix.package ]}:$PATH
    exec ${pkgs.python3}/bin/python3 -I ${./nix_build_retry.py} "$@"
  '';
in
{
  options.dotfiles.buildAhead.enable = lib.mkEnableOption ''
    building this host's next system from main the day before the Sunday
    upgrade, without activating it, and the nix-build-retry command
  '';

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ retry ];

    # A failure leaves the running system alone and is reported a day early.
    dotfiles.kumaPush.units = [ name ];
    dotfiles.kumaPush.failureUnits = [ name ];

    systemd.services.${name} = {
      description = "Build the next system from main without activating it";
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
      path = [ pkgs.git ];
      # Build through the daemon as an unprivileged user.
      environment = {
        HOME = "/var/lib/${name}";
        NIX_REMOTE = "daemon";
      };
      serviceConfig = {
        Type = "oneshot";
        DynamicUser = true;
        StateDirectory = name;
        WorkingDirectory = "/var/lib/${name}";
        TimeoutStartSec = "8h";
        # The result link keeps the build from being garbage collected.
        ExecStart = lib.escapeShellArgs [
          "${retry}/bin/nix-build-retry"
          "--refresh"
          "--out-link"
          "/var/lib/${name}/result"
          "git+https://github.com/iamjadesmith/dotfiles.git?ref=main&dir=nix#nixosConfigurations.${config.networking.hostName}.config.system.build.toplevel"
        ];
      };
    };

    systemd.timers.${name} = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "Sat *-*-* 04:00:00";
        Persistent = true;
      };
    };
  };
}
