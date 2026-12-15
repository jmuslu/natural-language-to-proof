#!/usr/bin/env bash
# Recreate the local NeST-CCG tagger (Tian, Song & Xia, EMNLP 2020; MIT
# license): pinned source clone + committed modern-torch patch, a CPU venv,
# and the published 425-tag BERT-large checkpoint. Everything it creates is
# git-ignored; nothing here is committed or needed by the Haskell build.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$HERE"
COMMIT=5a1dbc28c84f9fabe3d34b84535de36f5f62e230
CKPT_URL="https://drive.google.com/drive/folders/1-2ArX2qBa8z8qK3GodM0kEi40-_gpmEO"
PYTHON="${PYTHON:-python3.12}"

if [ ! -d repo/.git ]; then
  git clone https://github.com/cuhksz-nlp/NeST-CCG.git repo
fi
git -C repo checkout -q "$COMMIT"
if git -C repo diff --quiet; then
  git -C repo apply "$HERE/nest_modern_torch.patch"
fi

if [ ! -x venv/bin/python ]; then
  "$PYTHON" -m venv venv
  venv/bin/pip install -q --extra-index-url https://download.pytorch.org/whl/cpu -r requirements.txt
fi

if [ ! -f ckpt/NeST_CCG.BERT.425/pytorch_model.bin ]; then
  mkdir -p ckpt
  (cd ckpt && ../venv/bin/gdown --folder "$CKPT_URL")
fi
sha256sum ckpt/NeST_CCG.BERT.425/pytorch_model.bin
echo "NeST ready: tagger/nest/venv/bin/python -I tagger/nest/write_cache.py --help"
