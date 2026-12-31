import unittest, tempfile, pathlib, json, runpy

class Seed(unittest.TestCase):
    def test_seed_no_overwrite(self):
        script=pathlib.Path(__file__).with_name('seed.py')
        self.assertTrue(script.exists())
        seed=runpy.run_path(str(script))['apply']
        with tempfile.TemporaryDirectory() as tmp:
            root=pathlib.Path(tmp)
            files={'.hermes/scripts/check.py':'first'}
            self.assertNotEqual(seed(root,files,False),0)
            self.assertFalse((root/'.hermes').exists())
            self.assertEqual(seed(root,files,True),0)
            p=root/next(iter(files));self.assertEqual(p.read_text(),'first')
            self.assertEqual(p.stat().st_mode & 0o077,0)
            p.write_text('new')
            self.assertNotEqual(seed(root,files,True),0)
            self.assertEqual(p.read_text(),'new')
            for bad in ['.ssh/authorized_keys','.hermes/state.db','.hermes/scripts/../../evil.py','/etc/evil']:
                with self.assertRaises(ValueError):seed(root,{bad:'x'},True)
            (root/'.hermes/scripts/link.py').symlink_to(p)
            with self.assertRaises(ValueError):seed(root,{'.hermes/scripts/link.py':'x'},True)

    def test_definition(self):
        f=runpy.run_path(str(pathlib.Path(__file__).with_name('seed.py')))
        self.assertIn('definitions',f)
        job=dict(id='test',prompt='go',schedule={'kind':'cron'},enabled=False,last_status='bad',last_run_at='old',next_run_at='old',repeat=dict(times=None,completed=8),state='paused')
        result=f['definitions']([job])[0]
        self.assertNotIn('last_status',result)
        self.assertNotIn('next_run_at',result)
        self.assertNotIn('last_run_at',result)
        self.assertEqual(result['repeat'],dict(times=None,completed=0))
        self.assertEqual(result['enabled'],False)
        self.assertEqual(result['schedule'],job['schedule'])

    def test_completion_history_is_not_configuration(self):
        f=runpy.run_path(str(pathlib.Path(__file__).with_name('seed.py')))
        spec=dict(id='x',enabled=True,prompt='go',schedule={'kind':'cron'})
        with tempfile.TemporaryDirectory() as tmp:
            root=pathlib.Path(tmp)
            p=root/'.hermes/cron/jobs.json';p.parent.mkdir(parents=True)
            old={'files':{},'jobs':[dict(spec,canonical_completions=['prior'])]}
            p.write_text(json.dumps({'jobs':[dict(spec,canonical_completions=['latest'])]}))
            before=p.read_bytes()
            self.assertEqual(f['restore'](root,old,False),0)
            self.assertEqual(before,p.read_bytes())
            self.assertEqual(f['definitions'](old['jobs']),[spec])
            p.write_text(json.dumps({'jobs':[dict(spec,enabled=False)]}))
            self.assertEqual(f['restore'](root,old,False),1)

    def test_new_file_drift(self):
        f=runpy.run_path(str(pathlib.Path(__file__).with_name('seed.py')))
        with tempfile.TemporaryDirectory() as a:
            root=pathlib.Path(a)
            p=root/'.hermes/cron/jobs.json';p.parent.mkdir(parents=True);p.write_text('{"jobs":[]}')
            doc=f['snapshot'](root)
            s=root/'.hermes/scripts/new.py';s.parent.mkdir();s.write_text('x')
            self.assertEqual(f['restore'](root,doc,False),1)

    def test_safe_restore(self):
        f=runpy.run_path(str(pathlib.Path(__file__).with_name('seed.py')))
        with tempfile.TemporaryDirectory() as a, tempfile.TemporaryDirectory() as b:
            src,dst=map(pathlib.Path,(a,b))
            for name in ('.config/systemd/user/hermes-web-link.service','.config/huginn-runtime/api-key','.config/huginn-opnsense/credentials.ini'):
                p=src/name;p.parent.mkdir(parents=True,exist_ok=True);p.write_text('x')
            p=src/'.hermes/cron/jobs.json';p.parent.mkdir(parents=True)
            job=dict(id='once',enabled=True,state='scheduled',schedule=dict(kind='once',run_at='2001-01-01T00:00:00Z'),repeat=dict(times=1,completed=0))
            p.write_text(json.dumps(dict(jobs=[job])))
            doc=f['snapshot'](src)
            self.assertEqual(set(doc['files']),{'.config/systemd/user/hermes-web-link.service'})
            self.assertTrue(doc['jobs'][0]['enabled'])
            self.assertEqual(f['restore'](dst,doc,True),0)
            restored=f['snapshot'](dst)['jobs'][0]
            self.assertFalse(restored['enabled']);self.assertEqual(restored['state'],'paused')
            self.assertEqual(f['restore'](src,doc,False),0)
            self.assertFalse((dst/'.config/systemd/user/default.target.wants').exists())

    def test_roundtrip(self):
        f=runpy.run_path(str(pathlib.Path(__file__).with_name('seed.py')))
        self.assertTrue(callable(f.get('snapshot')))
        with tempfile.TemporaryDirectory() as a, tempfile.TemporaryDirectory() as b:
            src,dst=map(pathlib.Path,(a,b))
            for name in ('.hermes/.env','.hermes/config.yaml','.config/huginn-opnsense/credentials.ini','.config/huginn-runtime/api-key','.hermes/state.db','.hermes/auth.json','.hermes/scripts/newsdesk_prompt.txt'):
                p=src/name;p.parent.mkdir(parents=True,exist_ok=True);p.write_text('x')
            p=src/'.hermes/cron/jobs.json';p.parent.mkdir();p.write_text('{"jobs":[]}')
            doc=f['snapshot'](src)
            self.assertNotIn('.hermes/state.db',doc['files'])
            self.assertNotIn('.hermes/auth.json',doc['files'])
            self.assertIn('.hermes/scripts/newsdesk_prompt.txt',doc['files'])
            self.assertEqual(f['restore'](dst,doc,True),0)
            self.assertEqual(f['snapshot'](dst),doc)
