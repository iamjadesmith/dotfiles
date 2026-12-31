"""Copy live SQLite databases consistently and tell Borg to skip the originals.

Usage: offsite_sqlite.py HOME STAGING SKIPPED_JSON
"""
import json, os, pathlib, shutil, sqlite3, sys

MAGIC = b'SQLite format 3\0'


def find(home, skipped):
    skipped = {home / name for name in skipped}
    for directory, names, files in os.walk(home):
        here = pathlib.Path(directory)
        names[:] = [n for n in names if here / n not in skipped and not (here / n).is_symlink()]
        for name in files:
            path = here / name
            if path in skipped or path.is_symlink() or not path.is_file():
                continue
            try:
                with path.open('rb') as handle:
                    if handle.read(16) == MAGIC:
                        yield path
            except (FileNotFoundError, PermissionError):
                continue


def copy(source, target):
    target.parent.mkdir(parents=True, exist_ok=True)
    wal = source.with_name(source.name + '-wal')
    modes = ['mode=ro']
    # A WAL database without sidecars cannot open on the unit's read-only mount.
    if not wal.exists() or not wal.stat().st_size:
        modes.append('mode=ro&immutable=1')
    for mode in modes:
        target.unlink(missing_ok=True)
        try:
            live = sqlite3.connect(source.as_uri() + '?' + mode, uri=True, timeout=30)
            try:
                saved = sqlite3.connect(target)
                try:
                    live.backup(saved)
                    if saved.execute('pragma quick_check').fetchone()[0] != 'ok':
                        raise sqlite3.DatabaseError('quick_check failed')
                finally:
                    saved.close()
            finally:
                live.close()
            shutil.copymode(source, target)
            return
        except sqlite3.Error as error:
            failure = error
    target.unlink(missing_ok=True)
    raise failure


def main(home, staging, skipped):
    os.umask(0o077)
    root = staging / 'sqlite'
    shutil.rmtree(root, ignore_errors=True)
    excluded, failed, done = [], [], 0
    for path in find(home, skipped):
        name = path.relative_to(home)
        try:
            copy(path, root / name)
        except (sqlite3.Error, OSError) as error:
            # Borg still takes the raw file, which is enough for minor databases.
            failed.append(name)
            print('Could not copy', name, type(error).__name__, error, file=sys.stderr)
            continue
        done += 1
        excluded += [f'pf:{path}{suffix}' for suffix in ('', '-wal', '-shm', '-journal')]
    (staging / 'exclude').write_text(''.join(line + '\n' for line in excluded))
    print('SQLite databases copied:', done, 'failed:', len(failed))
    if any(name.parts[0] == '.hermes' for name in failed):
        sys.exit('A Hermes database could not be copied')


if __name__ == '__main__':
    main(pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]), json.loads(pathlib.Path(sys.argv[3]).read_text()))
