# Hermes guest

Use the shared server Home Manager profile. Before the first interactive login, check out the reviewed dotfiles revision as `jade` at `~/.dotfiles`. Neovim, Starship, OpenCode and the shell aliases refer to files in that checkout, not copies in the Nix store. Keep the checkout in sync with the system revision.

Build from `nix/` with `nix build .#nixosConfigurations.hermes.config.system.build.toplevel`.
For a fresh guest, build `.#nixosConfigurations.hermes.config.system.build.diskoImagesScript` and run its output in an empty directory on a KVM builder. Import `main.qcow2` as a **new** 200 GiB VirtIO SCSI disk, attach a separate EFI disk (no Secure Boot), use Q35/OVMF and enable the QEMU guest agent. Never partition a live guest. Check the intended network and host key via the guest agent before SSH. The guest uses DHCP. Register the assigned address in local DNS only at handoff.

The system intentionally does not self-update. Update the release tag in `flake.nix` and matching version argument in `services.nix` together; verify the lock revision against the peeled upstream tag. Build, test, and only then activate.

## Native runtime checks

Keep `~/.hermes/tools` out of restores from non-Nix machines. A recorded PM Python
there makes unpinned cron scripts look for a dependency venv inside the immutable
package instead of using the Nix environment. Preserve an old cache outside the
active path rather than editing `facts.json` or installing generic binaries.
Use the flake for Python, Node and Chromium. The managed browser override in
`/etc/hermes/config.yaml` takes precedence over the per-profile browser path.

Run `hermes-runtime-check` as Jade after upgrades. It runs a temporary unpinned
script and checks a fresh local browser's DevTools endpoint without invoking the
model, reading production jobs or delivering messages. On the live guest the
same check runs at boot and when its unit changes; inspect `systemctl status
hermes-runtime-check` and `journalctl -u hermes-runtime-check`. Failure does not
block the gateway. Recheck actual browser automation and scheduled ticks too.

## Recovery and promotion

The flake does not contain credentials, or conversation data. Keep a separate protected backup of the guest. When restoring a whole VM, disconnect the NIC before its first boot, remove any restored `/etc/hermes-live` marker and stop the gateway and Mobile SSH link before reconnecting. Keep restored machines isolated from the production writer.

1. Stop the old gateway and Mobile tunnel from an independent console. Confirm scheduled work has drained. Take a final consistent snapshot including SQLite sidecars or use SQLite backup. Preserve the original before schema upgrades.
2. Privately restore the writable profile at `~/.hermes` (including auth, skills, sessions, jobs, plugin data and memory), and required SSH credentials, browser settings, projects and helper state. Verify ownership and permissions. Do not bring over old interpreters, installers, caches, service files, PID files or sockets. Do not import LiveSync. Never use Git or a Nix store path to transport secrets.
3. With a disposable home, test database integrity and counts. Confirm strict SSH trust for the reverse tunnel, firewall, loopback binds and browser functionality. Verify jobs and next-run dates. Confirm the old writer is offline.
4. Only with explicit cutover approval create the root-owned `/etc/hermes-live` marker and start `hermes-gateway` and the separately managed `hermes-web-link` user units. Verify authentication, real client requests, approval prompts, scheduled delivery and backup recovery before retiring the source.
5. Rollback: remove the marker **and stop** `hermes-web-link` and `hermes-gateway` via the user manager. Preserve/reconcile new writes before bringing the old writer and routes back. A Nix generation rollback does not revert a database upgrade.

## Private configuration and off-host checks

Before switching to this generation, provision `~jade/.local/state/hermes-private/seed.yaml`
(mode 0600, parent 0700). Keep this SOPS ciphertext outside Git. Mini holds the separate
`~/hermes-recovery/hermes-seed-v1.sops.yaml` recovery copy. A replacement host needs the
original SSH host identity restored securely, or Jade must re-encrypt for the new host
using the updated `.sops.yaml` rule (`private/hermes/seed.yaml`). Do not activate a
new generation without a readable seed. SOPS opens the seed at activation in `/run/secrets`.

As jade, `hermes-seed audit` compares live files and normalized jobs to the captured
configuration; `hermes-seed rehearse` restores into a temporary runtime directory and
compares the result. `hermes-seed install` is only for a non-live, stopped target. It
fills missing files, never replaces existing files, and reports conflicts. It resets
execution counters and calculates future deadlines only for a missing job file.
Finite or non-cron jobs restore paused regardless of their original deadline. Review
these manually before resuming. Restore the Mobile link file but enable it separately
only at authorized cutover. Do not replay retired adapter files: old seeds require
their matching historical utility in isolation. The live 04:15 hermes-seed-audit.timer
records drift as a failed unit without rewriting the baseline. Inspect with
`journalctl -u hermes-seed-audit`. It compares the scoped file inventory and job
definitions, not arbitrary home files. Keep all private tooling and financial state
in encrypted VM backups, never in Git. The dedicated backup storage handles Hermes
retention; keep the datastore root prune non-recursive and verify all namespaces.
This is an explicit recovery baseline, not continuous synchronization. Prioritize the
latest encrypted VM backup for history, OAuth sessions, memories and databases.

To refresh after reviewing changes, from the nix directory on Hermes, use a new output
filename and compare against live state before replacing the encrypted baseline:

```bash
set -euo pipefail
umask 077
f="$HOME/.local/state/hermes-private/seed.yaml.next"
test ! -e "$f"
hermes-python hosts/hermes/seed.py export | python3 -c 'import json,sys;print(json.dumps({"seed":sys.stdin.read()}))' | sops encrypt --filename-override private/hermes/seed.yaml --input-type json --output-type yaml /dev/stdin > "$f"
```

Retain the previous ciphertext, verify decryption, activate, audit, rehearse and update
the off-host encrypted copy. Do not print the export or place it in a checkout.

Mjolnir's `hermes-watch.timer` checks every two minutes. `journalctl -u hermes-watch`
shows failures. This depends on jade's existing SSH access to Hermes and Mini; Mini uses
its existing pinned Proxmox host alias for a read-only PBS inventory. A backup more than
26 hours old fails. Freshness does not prove restorability. To enable external alerts,
create a Push monitor in Kuma (e.g. 5 minute heartbeat, notify via Discord) and place
its URL in `/var/lib/hermes-watch/url` on Mjolnir, root-only 0600. Start the service
and verify `Kuma acknowledged` and the heartbeat in the dashboard. When the URL is
absent the service logs locally only. Never commit a Push URL.
