"""Check workflow gates and simulate the remote Docker CLI without a host."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


HERE = Path(__file__).resolve().parent


class Deployment(unittest.TestCase):
    def test_missing_names_and_no_values(self):
        with tempfile.TemporaryDirectory() as path:
            output = Path(path) / 'output'
            for names in (['BACKEND_HOST', 'BACKEND_PATH', 'BACKEND_SSH_KEY', 'BACKEND_SSH_USER', 'BACKEND_KNOWN_HOSTS'],
                          ['NVIDIA_API_KEY', 'VIGIL_LLM_BASE_URL', 'VIGIL_LLM_MODEL', 'VIGIL_LLM_PROVIDER']):
                for missing in [None, *names]:
                    env = {key: 'private-fixture' for key in names if key != missing}
                    env['GITHUB_OUTPUT'] = str(output)
                    log = subprocess.check_output(['bash', HERE / 'check_secrets.sh', *names], env=env, text=True)
                    self.assertEqual(log, f'::notice::Missing secret: {missing}\n' if missing else '')
                    self.assertEqual(output.read_text().splitlines()[-1], 'ready=false' if missing else 'ready=true')

    def test_activation_and_rollback(self):
        with tempfile.TemporaryDirectory() as path:
            root = Path(path)
            (root / 'backend.env').write_text('ENV=production\n')
            (root / 'backend.env').chmod(0o600)
            docker = root / 'docker'
            docker.write_text('''#!/bin/bash
echo "$*" >> calls
case "$*" in
  'container inspect vigil-backend-previous') exit 1;;
  *vigil.managed*) echo yes;;
  *vigil.release*) echo "$SHA";;
  *State.Health*) echo "$HEALTH";;
esac
exit 0
''')
            docker.chmod(0o700)
            (root / 'sleep').symlink_to('/bin/true')
            for healthy in [True, False]:
                (root / 'calls').write_text('')
                env = dict(os.environ, PATH=path + ':' + os.environ['PATH'], SHA='a'*40,
                           HEALTH='healthy' if healthy else 'unhealthy')
                result = subprocess.run(['bash', HERE / 'activate_backend.sh', path, env['SHA']],
                                        env=env, capture_output=True)
                self.assertEqual(result.returncode, 0 if healthy else 1)
                calls = (root / 'calls').read_text().splitlines()
                self.assertIn('stop vigil-backend-previous', calls)
                self.assertEqual(calls[-1], 'rm vigil-backend-previous' if healthy else 'start vigil-backend')
