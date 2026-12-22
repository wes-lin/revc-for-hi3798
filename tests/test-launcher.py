#!/usr/bin/env python3
"""Exercise runtime/revc.sh with a fake engine, no target hardware."""
import fcntl, json, pathlib, shlex, subprocess, tempfile

repo = pathlib.Path(__file__).resolve().parents[1]

with tempfile.TemporaryDirectory(prefix='revc-launch-') as tmp:
    base = pathlib.Path(tmp)
    port = base / 'port'
    (port / 'gamedata/models').mkdir(parents=True)
    (port / 'gamedata/models/gta3.img').write_text('fake')
    storage = base / 'storage'
    storage.mkdir()
    runtime = base / 'runtime'
    (runtime / 'bin').mkdir(parents=True)

    def executable(path, text):
        path.write_text(text)
        path.chmod(0o755)

    executable(runtime / 'bin/histb-controller-db-select',
               '#!/bin/sh\nprintf "db-from-launcher\\n"\n')
    executable(runtime / 'bin/histb-fb-alpha', '''#!/usr/bin/env python3
import os, pathlib, sys
p = pathlib.Path(os.environ['MOCK_ALPHA'])
if sys.argv[1] == 'get':
    print(p.read_text().strip())
elif sys.argv[1] == 'opaque':
    p.write_text('opaque')
elif sys.argv[1] == 'restore':
    p.write_text(sys.argv[2])
''')
    executable(port / 'reVC', '''#!/usr/bin/env python3
import json, os, pathlib, sys
pathlib.Path(os.environ['MOCK_REPORT']).write_text(json.dumps({
    'argv': sys.argv[1:],
    'cwd': os.getcwd(),
    'db': os.environ.get('HISTB_GAMECONTROLLERDB'),
    'sdl_db': os.environ.get('SDL_GAMECONTROLLERCONFIG_FILE'),
}))
sys.exit(0)
''')
    alpha = base / 'alpha'
    alpha.write_text('original')
    audio = base / 'audio'
    audio.write_text('busy\n')

    launcher = port / 'revc.sh'
    source = (repo / 'runtime/revc.sh').read_text()
    source = source.replace('/opt/emuelec', shlex.quote(str(runtime)))
    source = source.replace('/var/run/histb-retroarch.lock',
                            shlex.quote(str(base / 'session.lock')))
    source = source.replace('/proc/asound/card0/pcm0p/sub0/status',
                            shlex.quote(str(audio)))
    # Keep the direct-run timeouts short so a refused launch fails quickly.
    source = source.replace('[ "$waited" -lt 10 ]', '[ "$waited" -lt 0 ]')
    source = source.replace('[ "$waited" -lt 8 ]', '[ "$waited" -lt 0 ]')
    executable(launcher, source)

    env = {
        'PATH': '/usr/bin:/bin', 'HOME': str(base),
        'HISTB_STORAGE_ROOT': str(storage),
        'MOCK_REPORT': str(base / 'report'),
        'MOCK_ALPHA': str(alpha),
    }

    # Under the dispatcher the launcher must not run its own controller, audio,
    # alpha or flock guards: the lock is held and the PCM is reported busy here.
    lock = open(base / 'session.lock', 'a+')
    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    try:
        result = subprocess.run([str(launcher), str(port / 'gamedata'), '--flag'],
                                env=dict(env, HISTB_PORT_DISPATCHER='1'),
                                capture_output=True, timeout=15)
        assert result.returncode == 0, result.stderr
        report = json.loads((base / 'report').read_text())
        assert report['argv'] == ['--flag'], report
        assert report['cwd'] == str(port / 'gamedata'), report
        assert report['db'] is None and report['sdl_db'] is None, report
        assert alpha.read_text() == 'original'
    finally:
        lock.close()

    # Direct invocation keeps the fallback guards: a busy PCM still stops it.
    result = subprocess.run([str(launcher), str(port / 'gamedata')],
                            env=env, capture_output=True, timeout=15)
    assert result.returncode == 3, (result.returncode, result.stderr)
    assert '音频设备被占用' in result.stderr.decode('utf-8'), result.stderr

    # Direct invocation with the PCM released selects the controller database,
    # makes the framebuffer opaque, runs the engine as a child and restores the
    # original alpha after the engine returns.
    audio.write_text('closed\n')
    report_path = base / 'report'
    if report_path.exists():
        report_path.unlink()
    result = subprocess.run([str(launcher), str(port / 'gamedata')],
                            env=env, capture_output=True, timeout=15)
    assert result.returncode == 0, result.stderr
    report = json.loads(report_path.read_text())
    assert report['db'] == 'db-from-launcher', report
    assert report['sdl_db'] == 'db-from-launcher', report
    assert alpha.read_text() == 'original'

print('reVC launcher: dispatcher skip and direct-run fallback passed')
