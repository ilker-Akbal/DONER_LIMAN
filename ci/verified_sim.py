"""Verify immutable Build 7 simulator evidence before continuing a CI-only revision."""
import hashlib
import io
import json
import os
from pathlib import Path
import subprocess
import zipfile

SOURCE = '6429575c07f1bfd906b73a711099b6ff5eb534e6'
RUN = 49409184458
ARTIFACTS = {
    'simulator': (16817468660, '93d95bc2b19fc181e9d1c13279a86cb8ab82b2b3057ab7992f979ec4f66c66e4'),
    'iPhone': (16821577539, '9d7aadf82807248bec49c6f9197f03a38d3acea22b120a085a1ab87de97bc6ce'),
    'iPad13': (16820636949, '8176952e183dc796f5193e2d47aeee4186c4cb702374f51b69db0dc1ed89448a'),
}
OUT = Path(os.environ['OUT'])
sha = lambda data: hashlib.sha256(data).hexdigest()


def require(condition):
    if not condition:
        raise ValueError("Build 7 evidence mismatch")


def load(label):
    artifact, expected = ARTIFACTS[label]
    raw = subprocess.check_output(['gh', 'api',
        f'repos/ilker-Akbal/DONER_LIMAN/actions/artifacts/{artifact}/zip'], timeout=240)
    require(sha(raw) == expected)
    return zipfile.ZipFile(io.BytesIO(raw))


def main():
    head = os.environ['GITHUB_SHA']
    require(os.environ['SIM_ARCH'] == 'x86_64')
    require(subprocess.check_output(['git', 'rev-parse', 'HEAD'], text=True).strip() == head)
    subprocess.run(['git', 'merge-base', '--is-ancestor', SOURCE, head], check=True)
    changes = subprocess.check_output(['git', 'diff', '--name-only', SOURCE, head], text=True)
    require(set(changes.splitlines()) <= {'.github/workflows/ios.yml', 'ci/verified_sim.py',
                                         'ci/simulator.py'})
    OUT.mkdir(parents=True, exist_ok=True)
    evidence = dict(source=SOURCE, checkedAgainst=head, run=RUN, artifacts=ARTIFACTS, verified=[])
    for device, size in [('iPhone', [1206, 2622]), ('iPad13', [2064, 2752])]:
        with load(device) as z:
            row = json.loads(z.read('simulator.json'))
            record, = row['devices']
            require(row['passed'] and record['passed'] and record['folder'] == device)
            require(record['runtime'] == '26.5' and record['nativeSize'] == size)
            require(record['backgroundResume'] and record['persistence']['event'] == 'pass')
            require(record['browserReturns'] == {f'{lang}-{page}':
                f'https://ilker-akbal.github.io/doner-liman/{lang}/{page}/'
                for lang in ('tr', 'en') for page in ('privacy', 'support')})
            require(row['networkIsolation'] == 'godot_tcp_udp_dns_denied')
            shots = record['screenshots']
            require(len(shots) == 25 and len({s['name'] for s in shots}) == 25)
            for s in shots:
                require(sha(z.read(device + '/' + s['name'] + '.png')) == s['sha256'])
            evidence['verified'].append(record['model'])
    with load('simulator') as z:
        require(SOURCE in z.read('toolchain.txt').decode().splitlines())
        require(sha(z.read('DonerLiman-Simulator.zip')) == z.read('simulator.sha256').decode().strip())
        for name in ('DonerLiman-Simulator.zip', 'simulator.sha256', 'sim-platform.txt',
                     'toolchain.txt', 'architecture-sim.json', 'project-sim.json'):
            (OUT / name).write_bytes(z.read(name))
    with (OUT / 'toolchain.txt').open('a') as log:
        log.write('Verified identical game and iOS test sources at\n' + head + '\n')
    (OUT / 'verified.json').write_text(json.dumps(evidence, indent=2))
    print("Verified original simulator archive, device evidence and unchanged sources:", evidence['verified'])


if __name__ == '__main__':
    main()
