import pathlib, sqlite3, tempfile, unittest

import offsite_sqlite


class Offsite(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.home = pathlib.Path(self.tmp.name) / 'home'
        self.staging = pathlib.Path(self.tmp.name) / 'staging'
        (self.home / '.hermes/cache').mkdir(parents=True)
        self.staging.mkdir()

    def database(self, name):
        path = self.home / name
        path.parent.mkdir(parents=True, exist_ok=True)
        db = sqlite3.connect(path)
        self.addCleanup(db.close)
        db.execute('pragma journal_mode=wal')
        db.execute('create table t(x)')
        db.execute('insert into t values (1)')
        db.commit()
        return db

    def test_uncheckpointed_rows_are_copied(self):
        self.database('.hermes/state.db')
        self.database('.hermes/cache/skip.db')
        (self.home / 'link.db').symlink_to(self.home / '.hermes/state.db')
        self.assertGreater((self.home / '.hermes/state.db-wal').stat().st_size, 0)
        offsite_sqlite.main(self.home, self.staging, ['.hermes/cache'])
        saved = sqlite3.connect(self.staging / 'sqlite/.hermes/state.db')
        self.addCleanup(saved.close)
        self.assertEqual(saved.execute('select x from t').fetchall(), [(1,)])
        excluded = (self.staging / 'exclude').read_text().splitlines()
        self.assertEqual(len(excluded), 4)
        self.assertIn(f'pf:{self.home}/.hermes/state.db-wal', excluded)
        self.assertFalse((self.staging / 'sqlite/.hermes/cache').exists())

    def test_damage_stops_only_for_hermes(self):
        bad = offsite_sqlite.MAGIC + b'broken' * 200
        (self.home / 'other.db').write_bytes(bad)
        offsite_sqlite.main(self.home, self.staging, [])
        self.assertEqual((self.staging / 'exclude').read_text(), '')
        (self.home / '.hermes/state.db').write_bytes(bad)
        with self.assertRaises(SystemExit):
            offsite_sqlite.main(self.home, self.staging, [])


if __name__ == '__main__':
    unittest.main()
