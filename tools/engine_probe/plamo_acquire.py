"""Explicit developer PLaMo 3 Translate fixture acquisition, never called by the product."""
import argparse
import json
from pathlib import Path
import re
import urllib.request

import smoke


MANIFEST = Path(__file__).parent / 'model' / 'plamo_fixtures.json'
MODEL = 'plamo-3-translate-0.8b-Q4_K_M.gguf'
TERMS = 'LICENSE/en'


def pins():
    manifest = json.loads(MANIFEST.read_text(encoding='utf-8'))
    revision = manifest['revision']
    prefix = manifest['repository'] + '/resolve/' + revision + '/'
    files = manifest['files']
    names = [item['name'] for item in files]
    if (not re.fullmatch('[0-9a-f]{40}', revision)
            or len(set(names)) != len(names)
            or MODEL not in names or TERMS not in names
            or any(not re.fullmatch('[0-9a-f]{64}', item['sha256'])
                   or item['size'] <= 0 for item in files)):
        raise RuntimeError('unreviewed fixture manifest')
    # Terms first: the weights are fetched only after the terms are verified.
    return prefix, sorted(files, key=lambda item: item['name'] == MODEL)


def acquire(directory, acceptance, timeout):
    prefix, files = pins()
    directory.mkdir()  # Exclusive owner; caller removes it on all exits.
    for item in files:
        path = directory / item['sha256']
        with urllib.request.urlopen(prefix + item['name'], timeout=timeout) as source, path.open('xb') as target:
            remaining = item['size']
            while block := source.read(min(1024 * 1024, remaining + 1)):
                remaining -= len(block)
                if remaining < 0:
                    raise RuntimeError('fixture exceeds pinned size')
                target.write(block)
        smoke.verify_file(path, item, gguf=item['name'] == MODEL)
        print('Acquired and verified: ' + json.dumps(item, sort_keys=True), flush=True)
        if item['name'] == TERMS and acceptance != item['sha256']:
            raise RuntimeError('explicit acceptance must equal verified PLaMo Community License SHA256 before weight acquisition')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--directory', type=Path, required=True)
    parser.add_argument('--accept-terms-sha256', required=True)
    parser.add_argument('--timeout-seconds', type=smoke.positive_seconds, required=True,
                        help='per network I/O timeout; workflow supplies total deadline')
    args = parser.parse_args()
    acquire(args.directory, args.accept_terms_sha256, args.timeout_seconds)
