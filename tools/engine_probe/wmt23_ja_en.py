"""One offline Japanese-to-English measurement. Never publish corpus or output text."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import xml.etree.ElementTree as ET

import mtme_compare
import plamo_quality as quality

XML_SHA256 = 'ed25056af609891111a7ee2e60d4b1c7a5309f7bff06bf5f5b16e2d89d040e56'
SELECTION = '15b50d0e21e658e0e8e91eaa2d61546b19ea86cd64b1db6d383945063d6f6606'
DOMAINS = ('ad', 'ec', 'news', 'qa', 'user_review')
WIDTH = 20


def digest(value):
    return hashlib.sha256(value.encode()).hexdigest()


def select(data):
    if hashlib.sha256(data).hexdigest() != XML_SHA256:
        raise ValueError('WMT23 release digest mismatch')
    docs = ET.fromstring(data).findall('./collection[@id="general"]/doc')
    keys, rows, systems = [], [], {}
    for domain in DOMAINS:
        group = sorted((d for d in docs if d.get('domain') == domain),
                       key=lambda d: digest(d.attrib['id']))
        for doc in group[:WIDTH]:
            prefix = doc.attrib['id'] + '\t'
            source = min(doc.find('src').iter('seg'),
                         key=lambda s: digest(prefix + s.attrib['id']))
            key = source.attrib['id']
            keys.append(prefix + key)

            def text(parent):
                segment, = (s for s in parent.iter('seg') if s.get('id') == key)
                if len(segment) or (segment.text or '').strip() in ('', '[No translation supplied]'):
                    raise ValueError('incomplete selected segment')
                return segment.text

            rows.append({'domain': domain, 'segment_id': len(rows), 'source': source.text,
                         'reference': text(doc.find('ref[@translator="refA"]'))})
            for hyp in doc.findall('hyp'):
                systems.setdefault(hyp.attrib['system'], []).append(text(hyp))
    if (digest('\n'.join(keys)) != SELECTION or len(systems) != 17 or
            any(len(values) != len(rows) for values in systems.values())):
        raise ValueError('incomplete WMT23 pairing')
    return rows, systems


def prepare(rows):
    result = subprocess.run(
        ['dart', 'run', 'tools/engine_probe/plamo_quality_prepare.dart', '--ja-en'],
        cwd=quality.ROOT.parents[1], input=json.dumps(rows).encode(), capture_output=True,
        timeout=120, check=True)
    data = json.loads(result.stdout)
    if (data['chunk_code_units'] != quality.RUNTIME_CONFIG['chunk_code_units'] or
            [{k: sample[k] for k in row} for sample, row in
             zip(data['samples'], rows, strict=True)] != rows):
        raise ValueError('prepared WMT23 rows do not match selection')
    return data['samples']


def measure(args):
    if args.terms_accepted_sha256 != quality.ACCEPTED_TERMS_SHA256:
        raise ValueError('license not accepted')
    rows, systems = select(args.dataset.read_bytes())
    samples = prepare(rows)
    metric = quality._metric()
    _, pins, model_pin = quality._model_pins()
    model = args.model_dir / quality.MODEL_SHA256
    quality._verify_model(model, pins, model_pin)
    outputs, failures, errors, splits, requested, completed = quality._translate_samples(
        samples, 'ja', 'en', args.runner, model, args.timeout_seconds)
    scored, count = quality._score_samples(samples, metric, outputs, failures)
    complete = not errors and count == len(DOMAINS) * WIDTH
    report = {
        'direction': 'ja-en', 'status': 'comparison_pending' if complete else 'incomplete',
        'provenance': {**quality._runtime_provenance('Japanese'),
                       'dataset_sha256': XML_SHA256, 'selected_id_digest': SELECTION,
                       'runner_sha256': quality._file_digest(args.runner)[1],
                       'source_revision': os.environ['GITHUB_SHA'],
                       'workflow_run': os.environ['GITHUB_RUN_ID']},
        'samples': scored, 'runner_errors': errors, 'retry_splits': splits,
        'chunks_requested': requested, 'chunks_completed': completed,
        'complete_examples': count,
    }
    quality._write_report(args.output, report)
    if not complete:
        return 1
    candidate = [row['sufficient_statistics'] for row in scored]
    stats = {name: [quality._segment_statistics(metric, value, row['reference'])
                    for row, value in zip(rows, values, strict=True)]
             for name, values in systems.items()}
    report.update(status='complete', score=quality._score_from_statistics(metric, candidate),
                  domains={domain: quality._score_from_statistics(metric, candidate[i * WIDTH:(i + 1) * WIDTH])
                           for i, domain in enumerate(DOMAINS)},
                  replicates=mtme_compare.REPLICATES, seed=mtme_compare.SEED,
                  margin=mtme_compare.MARGIN,
                  comparison=mtme_compare.paired(metric, candidate, stats, width=WIDTH))
    quality._write_report(args.output, report)
    return 0


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    for option in ('dataset', 'model-dir', 'runner', 'output'):
        parser.add_argument('--' + option, type=Path, required=True)
    parser.add_argument('--terms-accepted-sha256', required=True)
    parser.add_argument('--timeout-seconds', type=int, required=True)
    try:
        raise SystemExit(measure(parser.parse_args()))
    except Exception as error:
        raise SystemExit('WMT23 measurement failed: ' + type(error).__name__) from None
