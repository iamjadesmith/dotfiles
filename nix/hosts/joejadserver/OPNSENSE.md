# OPNsense recovery on JoeJadServer

Hourly HTTPS download of latest configuration history entry. An unchanged export does not produce a new file. Local /var/lib/opnsense-backup keeps 30 days and always the most recent revision. Daily 02:15 local time Borg archives include all retained files. Older revisions can therefore expire later off-site. Check systemctl list-timers 'opnsense-*' and journalctl -u opnsense-backup -u opnsense-offsite. Failure messages use wall (logged-in terminals only).

From a private shell on JoeJadServer, inspect available archives and pick an exact filename (timestamp-digest.age):

```bash
sudo opnsense-borg list
sudo opnsense-borg list ::ARCHIVE
```

Recover to a private temporary directory on tmpfs, substituting the archive and file chosen above:

```bash
set -eo pipefail
umask 077
work=$(mktemp -d /dev/shm/opnsense.XXXXXXXX)
file=TIMESTAMP-DIGEST.age
sudo opnsense-borg extract --stdout ::ARCHIVE "$file" | sudo age -d -i /etc/ssh/ssh_host_ed25519_key > "$work/config.xml"
digest=${file#*-}
printf '%s  %s\n' "${digest%.age}" "$work/config.xml" | sha256sum -c -
```

For a local copy replace Borg extract with sudo cat /var/lib/opnsense-backup/FILE.age. Transfer XML only over a trusted channel. In System > Configuration > Backups restore full XML on isolated replacement hardware first. Check NIC mapping, VLANs, plugins and management connectivity before cutover. Remove the unencrypted XML immediately after use.

If JoeJadServer is lost, use Borg 1.x with authorized SSH access to borg@sorserver:/var/lib/borg/opnsense and JoeJadServer's Borg passphrase. Decrypt the extracted age file with Jade's private age identity instead of the server SSH key. Keep those recovery credentials and an encrypted known-good copy accessible independent of LAN routing. The API credential is SOPS-encrypted separately; rotate it if account scope changes.
