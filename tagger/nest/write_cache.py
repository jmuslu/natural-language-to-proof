#!/usr/bin/env python
"""Write the NeST tag cache the Haskell parser reads (NL2Proof.Syntax.TagSource).

Sentences are taken as the PARSER'S OWN tokens: documents go through the
nl2proof-tag-tokens executable, which prints each sentence's cache key, parser
tokens and NeST input tokens (same token count; only brackets and double quotes
respelled as in CCGbank). NeST tags the NeST input; the cache stores the parser
tokens, so the two never diverge.

  tagger/nest/venv/bin/python -I tagger/nest/write_cache.py \\
      --jsonl cases.jsonl --field text --output tagger/nest/cache/tags.tsv

Inputs: --texts FILE (one document per line) and/or --jsonl FILE with one or
more --field NAME (a string, or an array of strings joined with newlines as the
parse-json context is). --merge keeps entries already in --output (headers must
agree). Probabilities are rounded to --decimals; candidates that round to 0 are
omitted. Entries are sorted by key, and the header has no timestamp, so the
same inputs and model give the same bytes.
"""
import argparse, hashlib, json, os, platform, subprocess, sys, time
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
PINNED_COMMIT = '5a1dbc28c84f9fabe3d34b84535de36f5f62e230'
MAGIC = 'NL2PROOF-TAGCACHE\t1'


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, 'rb') as f:
        for block in iter(lambda: f.read(1 << 20), b''):
            h.update(block)
    return h.hexdigest()


def documents(args):
    docs = []
    for path in args.texts:
        docs += [line.rstrip('\n') for line in open(path, encoding='utf-8')]
    for path in args.jsonl:
        if not args.field:
            sys.exit('--jsonl needs at least one --field')
        for line in open(path, encoding='utf-8'):
            if not line.strip():
                continue
            row = json.loads(line)
            for name in args.field:
                value = row.get(name)
                if isinstance(value, str):
                    docs.append(value)
                elif isinstance(value, list) and all(isinstance(v, str) for v in value):
                    docs.append('\n'.join(value))
    # The tokenizer reads one document per line; a newline is whitespace to it.
    return [' '.join(d.split('\n')) for d in docs]


def parser_sentences(docs, tokens_bin):
    if tokens_bin is None:
        tokens_bin = subprocess.check_output(['cabal', 'list-bin', 'nl2proof-tag-tokens'],
                                             cwd=ROOT, text=True).strip()
    out = subprocess.run([tokens_bin], input=''.join(d + '\n' for d in docs),
                         capture_output=True, text=True, check=True).stdout
    sents = {}
    for line in out.splitlines():
        key, ptoks, ntoks = line.split('\t')
        ptoks, ntoks = ptoks.split(' '), ntoks.split(' ')
        assert len(ptoks) == len(ntoks), line
        sents[key] = (ptoks, ntoks)
    return sents


def read_cache(path):
    header, entries = {}, {}
    lines = Path(path).read_text(encoding='utf-8').splitlines()
    if not lines or lines[0] != MAGIC:
        sys.exit(f'{path}: not a tag cache')
    i = 1
    while i < len(lines):
        f = lines[i].split('\t')
        if f[0] == 'H':
            header[f[1]] = f[2]
            i += 1
        elif f[0] == 'S':
            n = len(f[2].split(' '))
            entries[f[1]] = [lines[i]] + lines[i + 1:i + 1 + n]
            i += 1 + n
        else:
            sys.exit(f'{path}:{i + 1}: unexpected record')
    return header, entries


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--texts', action='append', default=[])
    ap.add_argument('--jsonl', action='append', default=[])
    ap.add_argument('--field', action='append', default=[])
    ap.add_argument('--output', default=str(ROOT / 'tagger/nest/cache/tags.tsv'))
    ap.add_argument('--merge', action='store_true')
    ap.add_argument('--tokens-bin')
    ap.add_argument('--repo', default=str(HERE / 'repo'))
    ap.add_argument('--model', default=str(HERE / 'ckpt/NeST_CCG.BERT.425'))
    ap.add_argument('--topk', type=int, default=5)
    ap.add_argument('--decimals', type=int, default=6)
    ap.add_argument('--threads', type=int, default=0)
    args = ap.parse_args()

    commit = subprocess.check_output(['git', '-C', args.repo, 'rev-parse', 'HEAD'], text=True).strip()
    if commit != PINNED_COMMIT:
        sys.exit(f'NeST clone at {commit}, expected {PINNED_COMMIT}; run tagger/nest/setup.sh')
    sents = parser_sentences(documents(args), args.tokens_bin)

    import torch
    if args.threads:
        torch.set_num_threads(args.threads)
    cpu = platform.processor() or platform.machine()
    try:
        cpu = next(l.split(':', 1)[1].strip() for l in open('/proc/cpuinfo') if l.startswith('model name'))
    except (OSError, StopIteration):
        pass
    header = {
        'nest_commit': commit,
        'checkpoint': Path(args.model).name,
        'checkpoint_sha256': sha256_file(Path(args.model) / 'pytorch_model.bin'),
        'torch': torch.__version__,
        'hardware': f'cpu {cpu}; torch threads {torch.get_num_threads()}',
        'topk': str(args.topk),
        'decimals': str(args.decimals),
        'nest_input': 'parser tokens one-for-one; brackets and double quotes in CCGbank spelling',
    }
    entries = {}
    if args.merge and Path(args.output).exists():
        old_header, entries = read_cache(args.output)
        for k in ('nest_commit', 'checkpoint_sha256', 'topk', 'decimals'):
            if old_header.get(k) != header[k]:
                sys.exit(f'--merge: header {k} differs ({old_header.get(k)} vs {header[k]})')
    todo = [k for k in sorted(sents) if k not in entries]
    print(f'{len(sents)} sentences, {len(todo)} to tag', file=sys.stderr)
    if todo:
        sys.path.insert(0, str(HERE))
        import predict
        t0 = time.time()
        m = predict.load(args.repo, args.model, args.threads)
        print(f'model loaded in {time.time() - t0:.1f}s', file=sys.stderr)
        for n, key in enumerate(todo, 1):
            ptoks, ntoks = sents[key]
            rows, _ = predict.tag(m, ntoks, args.topk)
            block = ['S\t%s\t%s' % (key, ' '.join(ptoks))]
            for i, (tok, row) in enumerate(zip(ptoks, rows)):
                cands = ['%s\t%.*f' % (lab, args.decimals, p) for lab, p in row
                         if round(p, args.decimals) > 0]
                block.append('\t'.join(['T', str(i), tok] + cands))
            entries[key] = block
            if n % 25 == 0:
                print(f'  {n}/{len(todo)} ({time.time() - t0:.0f}s)', file=sys.stderr)
    out = [MAGIC] + ['H\t%s\t%s' % kv for kv in header.items()]
    for key in sorted(entries):
        out += entries[key]
    Path(args.output).parent.mkdir(parents=True, exist_ok=True)
    Path(args.output).write_text('\n'.join(out) + '\n', encoding='utf-8')
    print(f'wrote {len(entries)} sentences to {args.output}', file=sys.stderr)


if __name__ == '__main__':
    main()
