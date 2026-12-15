#!/usr/bin/env python
"""Raw-token inference for NeST-CCG (no gold labels).

Usage: venv/bin/python -I predict.py --repo repo --model ckpt/NeST_CCG.BERT.425 [--topk 5] < sents.txt > out.jsonl
Input: one pre-tokenized sentence per line (whitespace tokens).
Output: one JSON object per sentence: {"tokens": [...], "tags": [[[cat, p], ...], ...], "chunks": [...], "secs": t}
Softmax is over the full label map (as in the repo's test()); specials (<PAD>,<UNK>,[CLS],[SEP])
are dropped from the top-k listing but their mass is not renormalised away.
write_cache.py imports load() and tag() from here.
"""
import argparse, json, sys, time

SPECIALS = {'<PAD>', '<UNK>', '[CLS]', '[SEP]'}


def chunks_for(sentence, gram2id, max_ngram_length):
    """Exact copy of NeSTCCG.load_data's lexicon chunking (greedy, merges overlapping matches)."""
    n_b = []
    chunk_start = chunk_end = 0
    lower_sent = [w.lower() for w in sentence]
    for i in range(len(lower_sent)):
        for length in range(min(max_ngram_length, len(lower_sent) - i), 0, -1):
            ngram = tuple(lower_sent[i: i + length])
            if ngram in gram2id:
                if chunk_start <= i < chunk_end:
                    chunk_end = max(chunk_end, i + length)
                    continue
                else:
                    if chunk_end > chunk_start:
                        n_b.append((chunk_start, chunk_end - 1))
                    chunk_start = i
                    chunk_end = i + length
    if chunk_end > chunk_start:
        n_b.append((chunk_start, chunk_end - 1))
    return n_b


def edges_for(n_b, use_in_chunk, use_cross_chunk):
    type_matching, ngram_index = [], []
    if use_in_chunk:
        for s, e in n_b:
            if not s == e:
                for i in range(s, e):
                    type_matching.append((i, i + 1, None))
                    type_matching.append((i + 1, i, None))
            ngram_index.append((s, e))
    if use_cross_chunk:
        for i in range(len(ngram_index) - 1):
            s_1, s_2 = ngram_index[i], ngram_index[i + 1]
            type_matching += [(s_1[0], s_2[0], None), (s_1[0], s_2[1], None),
                              (s_1[1], s_2[0], None), (s_1[1], s_2[1], None)]
    return type_matching


def load(repo, model, threads=0):
    """Load the patched NeST model on CPU (deterministic eval mode)."""
    sys.path.insert(0, repo)
    import torch
    from nest_ccg_model import NeSTCCG
    torch.manual_seed(42)
    if threads:
        torch.set_num_threads(threads)
    m = NeSTCCG.load_model(model)
    m.eval()
    return m


def tag(m, toks, topk):
    """Top-k (category, probability) per token for one tokenized sentence."""
    import torch
    import torch.nn.functional as F
    from nest_ccg_model import InputExample
    hp = m.hpara
    n_b = chunks_for(toks, m.gram2id, hp['max_ngram_length'])
    tm = edges_for(n_b, hp['use_in_chunk'], hp['use_cross_chunk'])
    ex = InputExample(guid='raw-0', text_a=' '.join(toks), label=['<UNK>'] * len(toks), type_matrix=tm)
    feats = m.convert_examples_to_features([ex])
    input_ids, input_mask, l_mask, _, segment_ids, valid_ids, adj = m.feature2input('cpu', feats)
    with torch.no_grad():
        logits = m(input_ids, segment_ids, input_mask, None, valid_ids, l_mask, adjacency_matrix=adj)
    probs = F.softmax(logits, dim=2)[0]
    out = []
    for j in range(len(toks)):
        p = probs[j + 1]  # position 0 is [CLS]
        vals, idx = torch.sort(p, descending=True)
        row = []
        for v, i in zip(vals.tolist(), idx.tolist()):
            lab = m.id2label[i]
            if lab in SPECIALS:
                continue
            row.append((lab, v))
            if len(row) == topk:
                break
        out.append(row)
    return out, n_b


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--repo', required=True)
    ap.add_argument('--model', required=True)
    ap.add_argument('--topk', type=int, default=5)
    ap.add_argument('--threads', type=int, default=0)
    args = ap.parse_args()
    t0 = time.time()
    m = load(args.repo, args.model, args.threads)
    print('loaded in %.1fs' % (time.time() - t0), file=sys.stderr)
    for line in sys.stdin:
        toks = line.split()
        if not toks:
            continue
        t1 = time.time()
        rows, n_b = tag(m, toks, args.topk)
        out = [[[lab, round(v, 5)] for lab, v in row] for row in rows]
        print(json.dumps({'tokens': toks, 'tags': out, 'chunks': n_b, 'secs': round(time.time() - t1, 3)}), flush=True)


if __name__ == '__main__':
    main()
