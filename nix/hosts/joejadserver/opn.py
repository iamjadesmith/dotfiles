import base64, hashlib, http.client, os, subprocess, sys, time
from pathlib import Path
import xml.etree.ElementTree as ET


def validate(data):
    try:
        root = ET.fromstring(data)
    except ET.ParseError:
        raise ValueError("Malformed XML") from None
    if root.tag != "opnsense" or not all(
        root.find(k) is not None for k in ("system", "interfaces", "filter", "revision")
    ):
        raise ValueError("Incomplete configuration")


def rotate(folder):
    files = sorted(folder.glob("*.age"), key=lambda f: f.stat().st_mtime)
    for f in files[:-1]:
        if f.stat().st_mtime < time.time() - 30 * 86400:
            f.unlink()


def save(folder, data, seal):
    validate(data)
    digest = hashlib.sha256(data).hexdigest()
    previous = sorted(folder.glob("*.age"))
    if (
        not previous
        or not previous[-1].name.endswith(digest + ".age")
        or not previous[-1].stat().st_size
    ):
        ciphertext = seal(data)
        stage = folder / ".partial"
        stage.write_bytes(ciphertext)
        stage.replace(folder / f"{time.time_ns()}-{digest}.age")
        print("New encrypted revision saved")
    else:
        print("Validated unchanged revision")
    rotate(folder)


def encrypt(data):
    return subprocess.run(
        [
            "age",
            "-r",
            "age1pe2tlqj0lgfdjfrv2ztcgaltgnyt82wdx4dwcgwt85q52l4ujpkq8qcycv",
            "-R",
            "/etc/ssh/ssh_host_ed25519_key.pub",
        ],
        input=data,
        stdout=subprocess.PIPE,
        check=True,
    ).stdout


if __name__ == "__main__":
    if sys.argv[1:] == ["verify"]:
        data = sys.stdin.buffer.read()
        validate(data)
        if hashlib.sha256(data).hexdigest() != os.environ["EXPECTED"]:
            raise ValueError("Digest mismatch")
        print("Restored XML structure and SHA-256 verified")
    else:
        credentials = (Path(os.environ["CREDENTIALS_DIRECTORY"]) / "api").read_text()
        fields = dict(
            line.strip().split("=", 1)
            for line in credentials.splitlines()
            if "=" in line
        )
        auth = base64.b64encode(
            (fields["key"] + ":" + fields["secret"]).encode()
        ).decode()
        connection = http.client.HTTPSConnection("opnsense.joejad.com", timeout=30)
        connection.request(
            "GET",
            "/api/core/backup/download/this",
            headers={"Authorization": "Basic " + auth},
        )
        response = connection.getresponse()
        if (
            response.status != 200
            or response.getheader("Content-Type", "").split(";")[0]
            != "application/octet-stream"
        ):
            raise RuntimeError(f"Backup API rejected: HTTP {response.status}")
        save(Path("/var/lib/opnsense-backup"), response.read(), encrypt)
