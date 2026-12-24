import json, os, pathlib, re, subprocess, sys, time, urllib.request
from concurrent.futures import ThreadPoolExecutor


def fresh(items, now):
    return any(str(x.get('vmid')) == '102' and x.get('encrypted')
               and x.get('volid','').startswith('vostro-hermes:backup/vm/102/')
               and 0 <= now - int(x['ctime']) < 26 * 3600 for x in items)


CHECKS = ('vm', 'api', 'gateway', 'tunnel', 'backup')

def summary(results):
    failed = [k for k in CHECKS if results.get(k) is not True]
    return ('down', ','.join(failed)) if failed else ('up', 'OK')


def push_url(raw, status, message):
    url = raw.strip().partition('?')[0]
    if not re.fullmatch(r'https://uptime[.]joejad[.]com/api/push/[a-zA-Z0-9_-]+', url):
        raise ValueError('bad monitor URL')
    return url+'?'+urllib.parse.urlencode({'status':status,'msg':message})


import shlex
import urllib.error
import urllib.parse


def probe(guest, tunnel, backup):
    def safe(fn):
        try:
            return fn()
        except Exception as exc:
            print('probe error:',type(exc).__name__,file=sys.stderr)
            return None
    with ThreadPoolExecutor(3) as pool:
        state,link,copy = pool.map(safe,[guest,tunnel,backup])
    state = state or {}
    return {**state, 'tunnel':bool(link and state.get('link')), 'backup':copy}


def ssh(host, command):
    return subprocess.check_output(['ssh','-oBatchMode=yes','-oStrictHostKeyChecking=yes',
        '-oConnectTimeout=6',host,command],text=True,stderr=subprocess.DEVNULL,timeout=25)


def guest():
    # The key never leaves the VM. Verify both authenticated and anonymous requests.
    code = """import http.client,json,pathlib,subprocess
units=subprocess.run(['systemctl','--user','is-active','hermes-gateway','huginn-api','huginn-link'],text=True,capture_output=True).stdout.split()
gateway,api,link=[x=='active' for x in units]
result=dict(vm=pathlib.Path('/etc/hermes-live').exists(),gateway=gateway,link=link,api=False)
def models(headers):
    conn=http.client.HTTPConnection('127.0.0.1',18642,timeout=4)
    conn.request('GET','/v1/models',headers=headers)
    reply=conn.getresponse();body=reply.read();conn.close();return reply.status,body
try:
    key=(pathlib.Path.home()/'.config/huginn-runtime/api-key').read_text().strip()
    status,body=models({'Authorization':'Bearer '+key})
    result['api']=api and models({})[0]==401 and status==200 and 'data' in json.loads(body)
except Exception:pass
print(json.dumps(result))"""
    return json.loads(ssh('hermes','python3 -c '+shlex.quote(code)))


def tunnel():
    try:
        urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect).open('http://127.0.0.1:18642/v1/models',timeout=5).close()
    except urllib.error.HTTPError as exc:
        return exc.code==401
    return False


def backups():
    cmd='pvesh get /nodes/pve/storage/vostro-hermes/content --vmid 102 --output-format json'
    rows=json.loads(ssh('mini','ssh -oBatchMode=yes -oStrictHostKeyChecking=yes -oHostKeyAlias=pve -oConnectTimeout=6 root@pve.joejad.lan '+shlex.quote(cmd)))
    return fresh(rows,time.time())


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self,*args,**kwargs):
        return None


if __name__=='__main__':
    results=probe(guest,tunnel,backups)
    status,message=summary(results)
    print('Hermes:', status, message, flush=True)
    path=pathlib.Path(os.environ.get('CREDENTIALS_DIRECTORY','/nonexistent'))/'monitor/url'
    if path.is_file():
        try:
            url=push_url(path.read_text(),status,message)
            with urllib.request.build_opener(urllib.request.ProxyHandler({}),NoRedirect).open(url,timeout=8) as r:
                if json.load(r).get('ok') is not True:raise ValueError()
            print('Kuma acknowledged')
        except Exception:
            sys.exit('Kuma notification failed')
    else:
        print('Local checks only: no Kuma push URL')
    sys.exit(0 if status=='up' else 1)
