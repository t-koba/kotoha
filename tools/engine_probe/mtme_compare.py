"""Paired screen of complete, source-bound PLaMo shards against released MTME systems."""
import argparse
import json
from pathlib import Path
import random
import tarfile
import tempfile

import plamo_quality as quality

ARCHIVE_SHA256 = '6708eec9aaa8a9deca5e370bdd0e23db4881aeca129f29d5281575eaa66c7e10'
REPLICATES = 10000
SEED = 42
MARGIN = -3.0


def released_files(archive, directions=quality.DIRECTIONS):
    if quality._file_digest(archive)[1] != ARCHIVE_SHA256:
        raise ValueError('MTME archive differs from the reviewed release')
    # All machine systems in the pinned release, excluding refA and posteditA.
    files = {}
    for lp in directions:
        systems = ['Gemini-1.5-Flash', 'Gemini-1.5-Pro', 'Google', 'Microsoft', 'Yandex']
        if lp == 'en-ja_JP':
            systems += ['Aya23', 'CommandR-plus', 'DeepL', 'Unbabel-Tower70B']
        files[f'sources/{lp}.jsonl'] = (lp, 'source')
        for system in systems:
            files[f'system-outputs/{lp}/{system}.jsonl'] = (lp, system)
    outputs = {lp: {} for lp in directions}
    with tarfile.open(archive, 'r|gz') as stream:
        for member in stream:
            path = Path(member.name).as_posix().removeprefix('mt-metrics-eval-v2/wmt24pp/')
            if path not in files:
                continue
            lp, name = files.pop(path)
            key = 'source' if name == 'source' else 'hypothesis'
            outputs[lp][name] = [json.loads(line)[key] for line in stream.extractfile(member)]
    if files:
        raise ValueError('Missing MTME release member')
    return outputs


def paired(metric, candidate, systems, *, width=quality.SAMPLES_PER_DOMAIN):
    def score(rows, indices):
        pooled = list(map(sum, zip(*(rows[i] for i in indices))))
        return metric._compute_score_from_stats(pooled).score

    if not candidate or len(candidate) % width or any(len(rows) != len(candidate) for rows in systems.values()):
        raise ValueError('incomplete paired strata')
    full = range(len(candidate))
    scores = {name: score(rows, full) for name, rows in systems.items()}
    best = max(scores, key=scores.get)
    rng = random.Random(SEED)
    differences = []
    for _ in range(REPLICATES):
        indices = [start + rng.randrange(width)
                   for start in range(0, len(candidate), width) for _ in range(width)]
        differences.append(score(candidate, indices) - max(
            score(rows, indices) for rows in systems.values()))
    lower = sorted(differences)[REPLICATES // 20 - 1]
    return {'scores': scores, 'best_released': best,
            'difference': score(candidate, full) - scores[best],
            'lower_95': lower, 'noninferiority_pass': lower >= MARGIN}


def compare(domain_rows, archive, dataset, directions=quality.DIRECTIONS):
    metric = quality._metric()
    comparisons = {}
    for lp, outputs in released_files(archive, directions).items():
        with (dataset / f'{lp}.jsonl').open(encoding='utf-8') as data:
            references = [json.loads(line) for line in data]
        if outputs.pop('source') != [row['source'] for row in references]:
            raise ValueError('MTME source order mismatch')
        positions = {(row['domain'], row['segment_id']): i
                     for i, row in enumerate(references) if not row['is_bad_source']}
        samples = [row for domain in quality.SAMPLE_DOMAINS for row in domain_rows[lp, domain]]
        indices = [positions[row['domain'], row['segment_id']] for row in samples]
        candidate = [row['sufficient_statistics'] for row in samples]
        systems = {}
        for name, texts in outputs.items():
            if len(texts) != len(references) or any(
                    not texts[i] or texts[i].strip() in ('', '[No translation supplied]')
                    for i in indices):
                raise ValueError('Incomplete MTME system')
            stats = [quality._segment_statistics(metric, texts[i], references[i]['target'])
                     for i in indices]
            if any(a[1::3] != b[1::3] for a, b in zip(candidate, stats)):
                raise ValueError('Reference n-gram counts differ')
            systems[name] = stats
        comparisons[lp] = paired(metric, candidate, systems)
    return {'archive_sha256': ARCHIVE_SHA256, 'replicates': REPLICATES, 'seed': SEED,
            'margin': MARGIN, 'directions': comparisons}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('archive', type=Path)
    parser.add_argument('reports_dir', type=Path)
    parser.add_argument('source_revision')
    parser.add_argument('output', type=Path)
    parser.add_argument('--directions', default='all')
    parser.add_argument('--context-mode', choices=quality.CONTEXT_MODES, default='none')
    args = parser.parse_args()
    directions = quality._parse_directions(args.directions)
    with tempfile.TemporaryDirectory() as directory:
        quality.acquire_dataset(directory, 60)
        report, complete = quality._aggregate_reports(
            args.reports_dir, args.source_revision,
            lambda rows: compare(rows, args.archive, Path(directory), directions),
            directions=directions, context_mode=args.context_mode)
    if not complete:
        raise SystemExit('Comparison requires all pinned samples and canaries')
    quality._write_report(args.output, report)
