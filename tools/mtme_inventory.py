"""Inventory released WMT24++ files against the quality screen, without extraction."""
import hashlib
import json
from pathlib import Path
import re
import sys
import tarfile
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent / 'engine_probe'))
import plamo_quality as quality


def inventory(archive, dataset):
    reports = {lp: {'outputs': {}} for lp in quality.DIRECTIONS}
    with tarfile.open(archive, 'r|gz') as stream:
        for member in stream:
            path = Path(member.name)
            if (path.parts[:2] != ('mt-metrics-eval-v2', 'wmt24pp') or
                    path.suffix not in ('.txt', '.jsonl')):
                continue
            match path.parts[2:]:
                case ('sources', _):
                    lp, field = path.stem, 'source'
                case ('system-outputs', lp, _):
                    field = 'hypothesis'
                case _:
                    continue
            if lp not in reports:
                continue
            if (not member.isfile() or member.size > quality.DATASET_MAX_BYTES
                    or not re.fullmatch(r'[A-Za-z0-9_.+-]{1,128}', path.name)):
                raise ValueError('Unexpected MTME member')
            data = stream.extractfile(member).read()
            lines = data.decode('utf-8').split('\n')
            if lines[-1] == '':
                lines.pop()
            values = ([json.loads(line)[field] for line in lines]
                      if path.suffix == '.jsonl' else [line.rstrip() for line in lines])
            entry = {'sha256': hashlib.sha256(data).hexdigest(), 'rows': len(values)}
            report = reports[lp]
            if field == 'source':
                if 'source' in report:
                    raise ValueError('Duplicate source')
                with (dataset / f'{lp}.jsonl').open(encoding='utf-8') as rows:
                    expected = [json.loads(row)['source'] for row in rows]
                report['source'] = dict(entry, name=path.name, expected=len(expected),
                                        aligned=values == expected,
                                        exact_pairs=sum(a == b for a, b in zip(values, expected)))
            else:
                outputs = report['outputs']
                if path.name in outputs or len(outputs) >= 128:
                    raise ValueError('Duplicate or excessive system outputs')
                entry['missing'] = sum(not v or v == '[No translation supplied]' for v in values)
                outputs[path.name] = entry
    return reports


if __name__ == '__main__':
    archive = Path(sys.argv[1])
    with tempfile.TemporaryDirectory() as directory:
        quality.acquire_dataset(directory, 60)
        reports = inventory(archive, Path(directory))
    print(json.dumps({'archive_sha256': quality._file_digest(archive)[1], 'directions': reports},
                     sort_keys=True, indent=2))
    if not all(r.get('source', {}).get('aligned') and any(
            o['rows'] == r['source']['rows'] for o in r['outputs'].values())
               for r in reports.values()):
        sys.exit('Missing or misaligned MTME coverage')
