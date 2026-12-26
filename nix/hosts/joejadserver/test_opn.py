import unittest, pathlib, tempfile, time, os
import opn


class Test(unittest.TestCase):
    def test_invalid(self):
        for b in (b"<html/>", b"<opnsense/>", b"<broken"):
            with self.assertRaises(ValueError):
                opn.validate(b)

    def test_rotate(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = pathlib.Path(tmp)
            a = folder / "1.age"
            a.touch()
            os.utime(a, (1, 1))
            opn.rotate(folder)
            self.assertTrue(a.exists())
            b = folder / "2.age"
            b.touch()
            opn.rotate(folder)
            self.assertEqual(list(folder.iterdir()), [b])

    def test_dedupe(self):
        with tempfile.TemporaryDirectory() as tmp:
            f = pathlib.Path(tmp)
            data = b"<opnsense><system/><interfaces/><filter/><revision/></opnsense>"
            calls = []

            def seal(x):
                calls.append(1)
                return b"encrypted"

            for _ in range(2):
                opn.save(f, data, seal)
            self.assertEqual(len(calls), 1)
            self.assertEqual(next(f.glob("*.age")).read_bytes(), b"encrypted")
            with self.assertRaises(ValueError):
                opn.save(f, b"bad", seal)
