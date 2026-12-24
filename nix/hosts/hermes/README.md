# Hermes guest

Use the shared server Home Manager profile. Before the first interactive login, check out the reviewed dotfiles revision as `jade` at `~/.dotfiles`. Neovim, Starship, OpenCode and the shell aliases refer to files in that checkout, not copies in the Nix store. Keep the checkout in sync with the system revision.

Build from `nix/` with `nix build .#nixosConfigurations.hermes.config.system.build.toplevel`.
For a fresh guest, build `.#nixosConfigurations.hermes.config.system.build.diskoImagesScript` and run its output in an empty directory on a KVM builder. Import `main.qcow2` as a **new** 200 GiB VirtIO SCSI disk, attach a separate EFI disk (no Secure Boot), use Q35/OVMF and enable the QEMU guest agent. Never partition a live guest. Check the intended network and host key via the guest agent before SSH. The guest uses DHCP. Register the assigned address in local DNS only at handoff.

The system intentionally does not self-update. Update the release tag in `flake.nix` and matching version argument in `services.nix` together; verify the lock revision against the peeled upstream tag. Build, test, and only then activate. Use `hermes-python` to run private adapter tests with the same dependencies as the gateway.

## Recovery and promotion

The flake does not contain credentials, conversation data, or the private adapter. Keep a separate protected backup of the guest. When restoring a whole VM, disconnect the NIC before its first boot, remove any restored `/etc/hermes-live` marker and stop all three user units before reconnecting. Keep restored machines isolated from the production writer.

1. Stop the old gateway, API and tunnel from an independent console. Confirm scheduled work has drained. Take a final consistent snapshot including SQLite sidecars or use SQLite backup. Preserve the original before schema upgrades.
2. Privately restore the writable profile at `~/.hermes` (including auth, skills, sessions, jobs, plugin data and memory), `~/.config/huginn-runtime` including its private key file, and required SSH credentials, browser settings, projects and helper state. Verify ownership and permissions. Do not bring over old interpreters, installers, caches, service files, PID files or sockets. Do not import LiveSync. Never use Git or a Nix store path to transport secrets.
3. With a disposable home, test database integrity, counts and the private adapter (`HERMES_EXEC_ASK=1 hermes-python -m unittest discover` in its directory). Confirm strict SSH trust for the reverse tunnel, firewall, loopback binds and browser functionality. Verify jobs and next-run dates. Confirm the old writer is offline.
4. Only with explicit cutover approval create the root-owned `/etc/hermes-live` marker and start the three user units. Verify authentication, real client requests, approval prompts, scheduled delivery and backup recovery before retiring the source.
5. Rollback: remove the marker **and stop** `huginn-link`, `huginn-api` and `hermes-gateway` via the user manager. Preserve/reconcile new writes before bringing the old writer and routes back. A Nix generation rollback does not revert a database upgrade.
