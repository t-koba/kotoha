#!/usr/bin/env python3
"""Developer-only PLaMo 3 Translate smoke at the pinned runtime.

Only the exact separately acquired public fixtures are accepted. The prompts
are the PFML3 forms Kotoha builds (lib/src/pfml3_prompt.dart): both translation
directions, the native auto switch, and one case carrying context, history,
glossary and polite form. This is a narrow load-and-generate check, NOT
language or quality coverage.
"""
import argparse
import json
from pathlib import Path
import re

try:
    import resource
except ImportError:  # Windows has no resource module; the Linux job measures it.
    resource = None

import smoke


MANIFEST = Path(__file__).parent / 'model' / 'plamo_fixtures.json'
MODEL = 'plamo-3-translate-0.8b-Q4_K_M.gguf'
TERMS = 'LICENSE/en'
BOS = '<|plamo:bos|>'
# The answer's script is the gate; the exact wording is model output.
JAPANESE = re.compile('[\u3040-\u30ff\u3400-\u4dbf\u4e00-\u9fff]')
LATIN = re.compile('[A-Za-z]')


class Case:
    """One PFML3 prompt and the checks its answer must satisfy."""

    def __init__(self, name, text, source, target, script, *, form=None,
                 glossary=(), context=None, history=(), required=(),
                 tokens=None):
        self.name = name
        self.script = script
        # A term the answer must keep, e.g. a glossary target.
        self.required = required
        # Per-case generation budget when the default is too small.
        self.tokens = tokens
        # Mirrors Pfml3Prompt.translation in lib/src/pfml3_prompt.dart.
        auto = target == 'auto'
        input_language = 'ja/en' if auto else source
        output_language = None if auto else target
        prompt = ['<|plamo:tag|>dataset<|plamo:msg|>translation']
        if context:
            prompt.append(f'<|plamo:tag|>context<|plamo:msg|>{context}')
        for source_text, translation in history:
            prompt.append('<|plamo:tag|>input')
            if input_language:
                prompt.append(f'<|plamo:key|>lang<|plamo:val|>{input_language}')
            prompt.append(f'<|plamo:msg|>{source_text}<|plamo:tag|>output')
            if output_language:
                prompt.append(f'<|plamo:key|>lang<|plamo:val|>{output_language}')
            prompt.append(f'<|plamo:msg|>{translation}')
        if glossary:
            prompt.append('<|plamo:tag|>glossary')
            for source_term, target_term in glossary:
                prompt.append(f'<|plamo:index|>{source_term}'
                              f'<|plamo:item|>{target_term}')
        prompt.append('<|plamo:tag|>input')
        if input_language:
            prompt.append(f'<|plamo:key|>lang<|plamo:val|>{input_language}')
        prompt.append(f'<|plamo:msg|>{text}<|plamo:tag|>output')
        if output_language:
            prompt.append(f'<|plamo:key|>lang<|plamo:val|>{output_language}')
        if form:
            prompt.append(f'<|plamo:key|>form<|plamo:val|>{form}')
        prompt.append('<|plamo:msg|>')
        self.prompt = ''.join(prompt)


CASES = (
    Case('en-ja', 'Hello, world.', 'en', 'ja', JAPANESE),
    Case('ja-en', 'こんにちは、世界。', 'ja', 'en', LATIN),
    Case('auto-target', 'こんにちは、世界。', None, 'auto', LATIN),
    Case('en-ja-context-history-glossary-polite',
         'Translate the meeting notes.',
         'en', 'ja', JAPANESE,
         form='polite',
         context='Kotoha is a translation workspace.',
         history=(('Good morning.', 'おはようございます。'),),
         glossary=(('meeting', '会議'),),
         required=('会議',),
         tokens=24),
)


def verify_fixtures(directory, acceptance):
    pins = {item['name']: item
            for item in json.loads(MANIFEST.read_text(encoding='utf-8'))['files']}
    for name in (TERMS, 'LICENSE/ja', MODEL):
        pin = pins[name]
        smoke.verify_file(directory / pin['sha256'], pin, gguf=name == MODEL)
        print(f'Verified {name}: {json.dumps(pin, sort_keys=True)}', flush=True)
        if name == TERMS and acceptance != pin['sha256']:
            raise RuntimeError('explicit per-invocation acceptance must equal verified PLaMo Community License SHA256')
    return directory / pins[MODEL]['sha256']


def generated_sample(stdout, stderr, truncated, prompt, script=JAPANESE):
    if truncated:
        raise RuntimeError('stdout truncated; cannot establish prompt/output boundary')
    text = stdout.decode('utf-8', errors='replace').replace('\r\n', '\n')
    # llama-simple tokenizes with add_special, so the vocabulary BOS precedes
    # the prompt. Some pins echo the prompt before generating; strip an exact
    # echo when present.
    generated = text
    for echo in (prompt, BOS + prompt):
        if generated.startswith(echo):
            generated = generated[len(echo):]
            break
    generated = generated.strip()
    # A partial echo keeps control tokens and, for a Latin target, would pass
    # the script gate on the prompt's own words; it is never a translation.
    if '<|plamo:' in generated:
        raise RuntimeError('generated text echoes the prompt')
    if not re.search(rb'(?m)^main: decoded [1-9][0-9]* tokens', stderr):
        raise RuntimeError('no positive decoded-token diagnostic')
    if not generated or not script.search(generated):
        raise RuntimeError('generated output did not contain the expected script')
    return generated


def checked_sample(case, stdout, stderr, truncated):
    """The generated-only answer, after the script and required-term gates."""
    sample = generated_sample(stdout, stderr, truncated, case.prompt, case.script)
    for required in case.required:
        if required not in sample:
            raise RuntimeError(
                f'{case.name} did not keep the required term {required!r}')
    return sample


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--executable', required=True, type=Path)
    parser.add_argument('--fixture-dir', required=True, type=Path)
    parser.add_argument('--accept-terms-sha256', required=True)
    parser.add_argument('--tokens', required=True, type=smoke.positive_int)
    parser.add_argument('--timeout-seconds', required=True, type=smoke.positive_seconds)
    parser.add_argument('--output-bytes', required=True, type=smoke.positive_int)
    args = parser.parse_args()
    model = verify_fixtures(args.fixture_dir, args.accept_terms_sha256).absolute()
    if not args.executable.is_file():
        parser.error('--executable must be the built llama-simple executable')
    for case in CASES:
        output = smoke.invoke(
            [str(args.executable.resolve()), '-m', str(model),
             '-n', str(case.tokens or args.tokens), '-ngl', '0', case.prompt],
            args.timeout_seconds, args.output_bytes, 0)
        sample = checked_sample(case, *output)
        print(f'PASS: PLaMo {case.name} generated-only sample: '
              + json.dumps(sample, ensure_ascii=True), flush=True)
    if resource is not None:
        # ru_maxrss is KiB on Linux; this is the peak of the loaded engine.
        peak_mib = resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss // 1024
        print(f'MEASURED: peak child RSS {peak_mib} MiB', flush=True)


if __name__ == '__main__':
    try:
        main()
    except (OSError, RuntimeError, UnicodeError) as error:
        raise SystemExit(f'FAIL: {error}') from error
