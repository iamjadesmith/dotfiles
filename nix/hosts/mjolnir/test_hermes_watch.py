import unittest, time, json, subprocess, sys, pathlib
from unittest.mock import patch

class Probes(unittest.TestCase):
    def test_encrypted_fresh(self):
        script=pathlib.Path(__file__).with_name('hermes-watch.py')
        self.assertTrue(script.exists(), 'missing independent probe')
        import runpy
        watch=runpy.run_path(str(script))
        now=int(time.time())
        item=dict(vmid=102,ctime=now,encrypted='fingerprint',volid='vostro-hermes:backup/vm/102/example')
        self.assertTrue(watch['fresh']([item],now))
        for bad in [dict(ctime=now-27*3600),dict(vmid=101),dict(encrypted=None),dict(ctime=now+60),dict(volid='other')]:
            self.assertFalse(watch['fresh']([{**item,**bad}],now))
        self.assertFalse(watch['fresh']([],now))

    def test_health_requires_auth_and_active_units(self):
        import runpy
        watch=runpy.run_path(str(pathlib.Path(__file__).with_name('hermes-watch.py')))
        self.assertIn('summary',watch)
        good={'vm':True,'api':True,'gateway':True,'tunnel':True,'backup':True}
        self.assertEqual(watch['summary'](good),('up','OK'))
        for key in good:
            self.assertEqual(watch['summary']({**good,key:False}),('down',key))
        self.assertEqual(watch['summary']({})[0],'down')

    def test_systemd_directory_credential(self):
        import runpy, tempfile, os
        with tempfile.TemporaryDirectory() as tmp:
            path=pathlib.Path(tmp)/'monitor_url'
            path.write_text('not-a-url')
            script=pathlib.Path(__file__).with_name('hermes-watch.py')
            with patch.dict(os.environ, CREDENTIALS_DIRECTORY=tmp):
                with patch('subprocess.check_output',side_effect=TimeoutError), patch('urllib.request.build_opener',side_effect=TimeoutError):
                    with self.assertRaises(SystemExit) as result:
                        runpy.run_path(str(script),run_name='__main__')
            self.assertEqual(result.exception.code,'Kuma notification failed')

    def test_push_no_redirect_or_foreign_origin(self):
        import runpy
        watch=runpy.run_path(str(pathlib.Path(__file__).with_name('hermes-watch.py')))
        self.assertTrue(callable(watch.get('push_url')))
        url='https://uptime.joejad.com/api/push/example'
        for bad in [url.replace('https:', 'http:'),url.replace('.com/', '.com.invalid/'),url+'#leak']:
            with self.assertRaises(ValueError):watch['push_url'](bad,'up','OK')
        self.assertEqual(watch['push_url'](url+'?status=up','down','api,tunnel'),url+'?status=down&msg=api%2Ctunnel')

    def test_tunnel_failure_does_not_mask_guest(self):
        import runpy
        w=runpy.run_path(str(pathlib.Path(__file__).with_name('hermes-watch.py')))
        self.assertTrue(callable(w.get('probe')))
        def failure():raise TimeoutError()
        self.assertEqual(w['summary'](w['probe'](lambda:dict(vm=True,api=True,gateway=True,link=True),failure,lambda:True)),('down','tunnel'))
        self.assertEqual(w['summary'](w['probe'](failure,lambda:True,lambda:True)),('down','vm,api,gateway,tunnel'))
