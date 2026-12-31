# End-to-end check of the Hermes and Sorserver backup modules in two VMs.
# From nix/: nix build --impure --no-link -L --expr 'import ./hosts/hermes/test-offsite.nix { flake = builtins.getFlake (toString ./.); }'
{ flake }:
let
  pkgs = flake.inputs.nixpkgs.legacyPackages.x86_64-linux;
  keys = pkgs.runCommand "test-keys" { nativeBuildInputs = [ pkgs.openssh ]; } ''
    mkdir $out
    ssh-keygen -q -t ed25519 -N "" -f $out/client
    ssh-keygen -q -t ed25519 -N "" -f $out/host
  '';
  common =
    { lib, ... }:
    {
      imports = [ ../../modules/dotfiles/kuma-push.nix ];
      # Stand-in for sops-nix, so no real secret enters the test.
      options.sops.secrets = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule (
            { name, ... }:
            {
              freeformType = lib.types.anything;
              options.path = lib.mkOption { default = "/run/test-secrets/${name}"; };
            }
          )
        );
      };
    };
in
pkgs.testers.runNixOSTest {
  name = "hermes-offsite";
  globalTimeout = 300;
  nodes.sorserver =
    { lib, pkgs, ... }:
    {
      imports = [
        common
        ../sorserver/hermes-offsite.nix
      ];
      virtualisation.emptyDiskImages = [ 1024 ];
      virtualisation.fileSystems."/var/lib/hermes-backup" = {
        device = "/dev/vdb";
        fsType = "btrfs";
        autoFormat = true;
      };
      networking.firewall.allowedTCPPorts = [ 22 ];
      networking.interfaces.eth1.ipv4.addresses = lib.mkAfter [
        {
          address = "100.71.178.10";
          prefixLength = 24;
        }
      ];
      services.openssh.enable = true;
      services.openssh.hostKeys = lib.mkForce [ ];
      services.openssh.extraConfig = "HostKey /etc/test-host-key";
      environment.etc."test-host-key" = {
        source = "${keys}/host";
        mode = "0600";
      };
      environment.systemPackages = [ pkgs.btrfs-progs ];
      services.borgbackup.repos.hermes.authorizedKeys = lib.mkForce [
        (builtins.readFile "${keys}/client.pub")
      ];
    };
  nodes.hermes =
    { lib, pkgs, ... }:
    {
      imports = [
        common
        ./offsite.nix
      ];
      users.users.jade = {
        isNormalUser = true;
      };
      networking.interfaces.eth1.ipv4.addresses = lib.mkAfter [
        {
          address = "100.71.178.11";
          prefixLength = 24;
        }
      ];
      environment.systemPackages = [ pkgs.sqlite ];
      services.borgbackup.jobs.offsite.environment.BORG_RSH =
        lib.mkForce "ssh -i /run/test-secrets/hermes-offsite-ssh-key -o BatchMode=yes -o StrictHostKeyChecking=no";
    };
  testScript = ''
    start_all()
    sorserver.wait_for_unit("sshd")
    sorserver.wait_until_succeeds("test $(stat -c %U /var/lib/hermes-backup/repo) = borg-hermes")
    hermes.wait_for_unit("multi-user.target")
    hermes.succeed(
        "install -d -m 0700 /run/test-secrets",
        "echo test-passphrase > /run/test-secrets/hermes-offsite-passphrase",
        "install -m 0400 ${keys}/client /run/test-secrets/hermes-offsite-ssh-key",
        "mkdir -p /var/lib/tailscale",
    )
    hermes.succeed(
        "su - jade -c 'mkdir -p .hermes/cache projects && echo note > .hermes/notes.md && echo junk > .hermes/cache/junk'"
    )
    # A writer keeps rows in the WAL while the backup runs.
    hermes.succeed(
        "su - jade -c 'sqlite3 .hermes/idle.db \"pragma journal_mode=wal; create table t(x); insert into t values(7);\"'"
    )
    hermes.succeed(
        "systemd-run --uid=jade --unit=writer bash -c '(echo \"pragma journal_mode=wal; pragma wal_autocheckpoint=0; create table t(x); insert into t values(42);\"; ${pkgs.coreutils}/bin/sleep infinity) | ${pkgs.sqlite}/bin/sqlite3 /home/jade/.hermes/state.db'"
    )
    hermes.wait_until_succeeds("test -s /home/jade/.hermes/state.db-wal", timeout=30)

    with subtest("a clone without the live marker does nothing"):
        hermes.succeed("systemctl start borgbackup-job-offsite")
        sorserver.fail("test -e /var/lib/hermes-backup/repo/config")
        sorserver.fail("systemctl start hermes-offsite-snapshot")

    with subtest("backup"):
        hermes.succeed("touch /etc/hermes-live")
        hermes.succeed("systemctl start borgbackup-job-offsite")
        print(hermes.succeed("journalctl -u borgbackup-job-offsite --no-pager -o cat"))
        hermes.fail("test -e /var/lib/hermes-offsite/sqlite")
        sorserver.succeed("systemctl start hermes-offsite-snapshot")

    with subtest("restore"):
        archive = hermes.succeed("borg-job-offsite list --short").strip()
        listing = hermes.succeed(f"borg-job-offsite list --short ::{archive}")
        assert "home/jade/.hermes/notes.md" in listing, listing
        assert "cache/junk" not in listing, listing
        assert "home/jade/.hermes/state.db" not in listing, listing
        assert "etc/ssh" in listing, listing
        hermes.succeed(f"mkdir /tmp/r && cd /tmp/r && borg-job-offsite extract ::{archive}")
        db = "/tmp/r/var/lib/hermes-offsite/sqlite/.hermes"
        assert hermes.succeed(f"sqlite3 {db}/state.db 'select x from t'").strip() == "42"
        assert hermes.succeed(f"sqlite3 {db}/idle.db 'select x from t'").strip() == "7"
        hermes.succeed(f"test $(stat -c %U {db}/state.db) = jade")

    with subtest("the Hermes key has no shell and no other path"):
        ssh = "ssh -i /run/test-secrets/hermes-offsite-ssh-key -o BatchMode=yes -o StrictHostKeyChecking=no borg-hermes@100.71.178.10"
        assert "uid=" not in hermes.execute(f"timeout 10 {ssh} id < /dev/null 2>&1")[1]
        hermes.fail("BORG_REPO= borg-job-offsite list borg-hermes@100.71.178.10:/var/lib/hermes-backup/snapshots")
        sorserver.fail("runuser -u borg-hermes -- ls /var/lib/hermes-backup/snapshots")

    with subtest("deletion by Hermes is recoverable from a snapshot"):
        # Borg empties the repository, then fails to remove the directory itself.
        hermes.execute("BORG_DELETE_I_KNOW_WHAT_I_AM_DOING=YES borg-job-offsite delete")
        sorserver.fail("test -e /var/lib/hermes-backup/repo/config")
        snap = sorserver.succeed("ls /var/lib/hermes-backup/snapshots").split()[0]
        sorserver.succeed(f"test -s /var/lib/hermes-backup/snapshots/{snap}/config")
        sorserver.fail("systemctl start hermes-offsite-snapshot")
        sorserver.succeed(
            f"cp -a /var/lib/hermes-backup/snapshots/{snap}/. /var/lib/hermes-backup/repo/"
        )
        assert archive in hermes.succeed("borg-job-offsite list --short")

    with subtest("only 14 snapshots are kept"):
        for i in range(16):
            sorserver.succeed(f"mkdir -p /x; btrfs subvolume snapshot -r /var/lib/hermes-backup/repo /var/lib/hermes-backup/snapshots/20200101T0000{i:02}")
        sorserver.succeed("systemctl start hermes-offsite-snapshot")
        kept = sorserver.succeed("ls /var/lib/hermes-backup/snapshots").split()
        assert len(kept) == 14 and snap in kept, kept
  '';
}
