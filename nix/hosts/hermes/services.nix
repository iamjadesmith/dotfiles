{
  inputs,
  pkgs,
  lib,
  ...
}:
let
  # Upstream's Nix function defaults to 0.0.0 even for tagged source.
  agent = inputs.hermes-agent.packages.${pkgs.stdenv.hostPlatform.system}.default.override {
    version = "1.1.0";
  };
  tools = with pkgs; [
    agent
    chromium
    python3
    nodejs
    uv
    ffmpeg-headless
    imagemagick
    gh
    git
    ripgrep
    fd
    jq
    coreutils
    curl
    rsync
    openssh
    bashInteractive
    sqlite
    unzip
    file
    procps
    iproute2
    iputils
    dnsutils
    tmux
  ];
  home = "/home/jade";
  runtime = "${home}/.config/huginn-runtime";
  unit = description: command: {
    inherit description;
    wantedBy = [ "default.target" ];
    unitConfig = {
      ConditionUser = "jade";
      # Explicit, root-owned promotion gate, absent on every new restore.
      ConditionPathExists = "/etc/hermes-live";
    };
    environment = {
      HERMES_HOME = "${home}/.hermes";
      PATH = lib.mkForce "${lib.makeBinPath tools}:/run/current-system/sw/bin:${home}/.local/bin";
      CHROME_PATH = "${pkgs.chromium}/bin/chromium";
    };
    serviceConfig = {
      WorkingDirectory = "${home}/.hermes";
      ExecStart = command;
      Restart = "always";
      RestartSec = 10;
      UMask = "0077";
      TimeoutStopSec = 120;
    };
  };
in
{
  # Keep supervised ssh -N tunnels independent of short-lived worker sessions.
  systemd.tmpfiles.rules = [ "d ${home}/.ssh/control 0700 jade users -" ];
  home-manager.users.jade.home.file.".ssh/config".text = ''
    Match originalhost mini,mjolnir.local user jade !sessiontype none
      ControlMaster auto
      ControlPath ~/.ssh/control/%C
      ControlPersist 10m
  '';

  # CHROME_PATH alone does not select the browser_exec backend. Hermes reads
  # this managed overlay for both the gateway and interactive invocations.
  environment.etc."hermes/config.yaml".text = builtins.toJSON {
    browser.executable_path = lib.getExe pkgs.chromium;
  };

  # Check at boot and when the unit or its Nix inputs change, outside gateway startup:
  # a broken browser should not prevent recovery over Discord.
  systemd.services.hermes-runtime-check = {
    description = "Check Hermes default cron and headless browser";
    wantedBy = [ "multi-user.target" ];
    after = [ "local-fs.target" ];
    unitConfig.ConditionPathExists = "/etc/hermes-live";
    path = tools;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      User = "jade";
      UMask = "0077";
      PrivateTmp = true;
      TimeoutStartSec = 90;
      ExecStart = "${agent.hermesVenv}/bin/python3 ${./runtime-smoke.py}";
    };
  };

  environment.systemPackages = tools ++ [
    (pkgs.writeShellScriptBin "hermes-runtime-check" ''
      export PATH="${lib.makeBinPath tools}:$PATH"
      exec ${agent.hermesVenv}/bin/python3 ${./runtime-smoke.py}
    '')
    (pkgs.writeShellScriptBin "hermes-python" ''
      exec ${agent.hermesVenv}/bin/python3 "$@"
    '')
  ];
  systemd.user.services = {
    hermes-gateway = lib.recursiveUpdate (unit "Hermes gateway" "${agent}/bin/hermes gateway run") {
      environment.HERMES_SUPERVISED_CHILD = "1";
      # discord.py probes libopus via ctypes at gateway startup.
      environment.LD_LIBRARY_PATH = lib.makeLibraryPath [ pkgs.libopus ];
    };
    huginn-api =
      lib.recursiveUpdate
        (unit "Huginn local API" "${agent.hermesVenv}/bin/python3 ${runtime}/adapter.py")
        {
          environment.HERMES_EXEC_ASK = "1";
        };
    huginn-link =
      (unit "Huginn reverse SSH link" (
        lib.concatStringsSep " " [
          "${pkgs.openssh}/bin/ssh -NT -o BatchMode=yes -o StrictHostKeyChecking=yes"
          "-o ExitOnForwardFailure=yes -o ServerAliveInterval=25 -o ServerAliveCountMax=3"
          "-o ConnectTimeout=10 -R 127.0.0.1:18642:127.0.0.1:18642 jade@mjolnir.local"
        ]
      ))
      // {
        after = [ "huginn-api.service" ];
        wants = [ "huginn-api.service" ];
      };
  };
}
