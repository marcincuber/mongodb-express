"""Check the packaged UI against a disposable MongoDB instance."""

import base64
import subprocess
import sys
import time
from urllib.error import HTTPError
from urllib.request import Request, urlopen
import uuid


def docker(*args):
    return subprocess.check_output(['docker', *args], text=True).strip()


def wait_for(check, description):
    deadline = time.monotonic() + 60
    while time.monotonic() < deadline:
        if check():
            return
        time.sleep(1)
    raise RuntimeError(f'Timed out waiting for {description}')


def main(image):
    network = 'mongo-express-auth-' + uuid.uuid4().hex[:10]
    database = network + '-db'
    web = network + '-ui'
    docker('network', 'create', network)
    try:
        docker('run', '-d', '--name', database, '--network', network, '--network-alias', 'mongo', 'mongo:8.0')

        def seed_database():
            return subprocess.run(
                ['docker', 'exec', database, 'mongosh', '--quiet', '--eval',
                 'db.getSiblingDB("basic_auth_smoke").createCollection("example")'],
                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            ).returncode == 0

        wait_for(seed_database, 'MongoDB')
        docker(
            'run', '-d', '--name', web, '--network', network, '-p', '127.0.0.1::8081',
            '-e', 'ME_CONFIG_MONGODB_URL=mongodb://mongo:27017/',
            '-e', 'ME_CONFIG_BASICAUTH_ENABLED=true',
            '-e', 'ME_CONFIG_BASICAUTH_USERNAME=smoke-user',
            '-e', 'ME_CONFIG_BASICAUTH_PASSWORD=smoke-password',
            '-e', 'ME_CONFIG_SITE_COOKIESECRET=smoke-cookie',
            '-e', 'ME_CONFIG_SITE_SESSIONSECRET=smoke-session',
            image,
        )
        address = 'http://' + docker('port', web, '8081/tcp')

        def request(path, credentials=None):
            headers = {}
            if credentials:
                token = base64.b64encode(credentials.encode()).decode()
                headers['Authorization'] = f'Basic {token}'
            try:
                with urlopen(Request(address + path, headers=headers), timeout=3) as response:
                    return response.status, response.headers, response.read()
            except HTTPError as error:
                return error.code, error.headers, b''
            except OSError:
                return None, {}, b''

        wait_for(lambda: request('/status')[0] == 200, 'mongo-express')
        for credentials in (None, 'smoke-user:wrong-password'):
            status, headers, _ = request('/', credentials)
            assert status == 401, f'Expected HTTP 401, got {status}'
            assert headers.get('WWW-Authenticate', '').startswith('Basic ')
        status, _, body = request('/', 'smoke-user:smoke-password')
        assert status == 200 and b'basic_auth_smoke' in body, f'Expected the MongoDB list, got HTTP {status}'
        print('PASS: Basic Auth rejects missing and invalid credentials and accepts valid credentials.')
    finally:
        subprocess.run(['docker', 'rm', '-fv', web, database], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        docker('network', 'rm', network)


if __name__ == '__main__':
    main(sys.argv[1])
