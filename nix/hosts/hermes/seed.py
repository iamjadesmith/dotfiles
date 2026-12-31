"""Audit or seed a stopped, non-production Hermes home. Never replace existing files."""
import argparse, json, os, pathlib, re, sys, tempfile

ALLOWED = re.compile(r'(?:\.hermes/(?:scripts/(?:[\w.-]+\.py|newsdesk_prompt\.txt)|plugins/(?:homeassistant|hermes-mobile-app-connector)/[\w./-]+|config\.yaml|\.env|cron/jobs\.json)|\.config/(?:systemd/user/hermes-web-link\.service))')


def apply(root, files, install):
    changes = 0
    for name in files:
        path = root / name
        if not ALLOWED.fullmatch(name) or '..' in path.parts or path.resolve() != path:
            raise ValueError('unsafe seed path')
    for name, content in files.items():
        path = root / name
        if install and not path.exists():
            path.parent.mkdir(parents=True, mode=0o700, exist_ok=True)
            with tempfile.NamedTemporaryFile(dir=path.parent) as temp:
                temp.write(content.encode()); temp.flush()
                os.fchmod(temp.fileno(), 0o700 if name.startswith('.hermes/scripts/') else 0o600)
                os.link(temp.name, path)
        if not path.is_file() or path.read_bytes() != content.encode():
            changes += 1
    return changes


def definitions(jobs):
    # Do not replay a claim, a previous execution or a stale deadline.
    result=[]
    for job in jobs:
        spec={k:v for k,v in job.items() if not k.startswith('last_') and k not in
              ('canonical_completions','fire_claim','failure_streak','monitor_state','next_run_at','paused_at','paused_reason')}
        if spec.get('repeat'):
            spec['repeat']={'times':spec['repeat']['times'],'completed':0}
        result.append(spec)
    return result


def snapshot(root):
    files={}
    for pattern in ['.hermes/config.yaml','.hermes/.env','.config/systemd/user/hermes-web-link.service',
                    '.hermes/scripts/*.py','.hermes/scripts/newsdesk_prompt.txt',
                    '.hermes/plugins/homeassistant/**/*','.hermes/plugins/hermes-mobile-app-connector/**/*']:
        for path in sorted(root.glob(pattern)):
            if not path.is_file() or '__pycache__' in path.parts or '.pytest_cache' in path.parts:
                continue
            name=path.relative_to(root).as_posix()
            if path.resolve()!=path or not ALLOWED.fullmatch(name):
                raise ValueError('unexpected file')
            files[name]=path.read_bytes().decode()
    jobs=json.loads((root/'.hermes/cron/jobs.json').read_text())['jobs']
    return {'files':files,'jobs':definitions(jobs)}


def recovery_jobs(jobs):
    result=[]
    for job in definitions(jobs):
        if job['schedule']['kind']!='cron' or (job.get('repeat') or {}).get('times') is not None:
            job.update(enabled=False,state='paused')
        result.append(job)
    return result


def restore(root, doc, install):
    expected=definitions(doc['jobs'])  # Normalize older encrypted seeds as well.
    jobs=root/'.hermes/cron/jobs.json'
    if install and not jobs.exists():
        from cron.jobs import compute_next_run
        ready=[]
        expected=recovery_jobs(expected)
        for job in expected:
            deadline=compute_next_run(job['schedule'],timezone=job.get('timezone')) if job['enabled'] else None
            if job['enabled'] and not deadline:raise ValueError('invalid schedule')
            ready.append(dict(job,next_run_at=deadline))
        apply(root,{'.hermes/cron/jobs.json':json.dumps({'jobs':ready})},True)
    if jobs.is_symlink():raise ValueError('unexpected job link')
    different=not jobs.is_file() or definitions(json.loads(jobs.read_text())['jobs'])!=expected
    extra=0
    if not install and jobs.is_file():
        extra=len(set(snapshot(root)['files'])-set(doc['files']))
    return apply(root,doc['files'],install)+int(different)+extra


if __name__=='__main__':
    os.umask(0o077)
    parser=argparse.ArgumentParser()
    parser.add_argument('mode',choices=['export','audit','install','rehearse'])
    mode=parser.parse_args().mode
    root=pathlib.Path.home()
    if mode=='export':
        if sys.stdout.isatty():sys.exit('Refusing plaintext terminal output')
        json.dump(snapshot(root),sys.stdout)
    else:
        doc=json.load(sys.stdin)
        if mode=='install' and pathlib.Path('/etc/hermes-live').exists():sys.exit('Production is active')
        if mode=='rehearse':
            with tempfile.TemporaryDirectory(dir=os.environ.get('XDG_RUNTIME_DIR','/dev/shm')) as tmp:
                target=pathlib.Path(tmp)
                changes=restore(target,doc,True)
                if snapshot(target)!=dict(doc,jobs=recovery_jobs(doc['jobs'])):sys.exit('Round-trip mismatch')
        else:
            changes=restore(root,doc,mode=='install')
        print('Seed:',len(doc['files']),'files,',len(doc['jobs']),'job definitions,',changes,'differences')
        sys.exit(int(bool(changes)))
