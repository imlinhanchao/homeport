#!/usr/bin/env bash
# 重新生成中文展示字体子集（仅包含页面实际用字）。
# 依赖：python3 + fonttools + brotli
#   python3 -m pip install --user fonttools brotli
set -euo pipefail
cd "$(dirname "$0")/.."

FONT="${1:-/usr/share/fonts/opentype/noto/NotoSerifCJK-Bold.ttc}"
FACE="${2:-2}"          # NotoSerifCJK-Bold.ttc 中 2 = Noto Serif CJK SC Bold
OUT="assets/fonts/homeport-serif-cjk.woff2"
CHARS="$(mktemp)"
trap 'rm -f "$CHARS"' EXIT

python3 - "$CHARS" <<'PY'
import sys
files = ['index.html', 'assets/js/site.js', 'assets/css/site.css',
         'assets/css/sections.css', 'assets/css/tokens.css']
text = ''
for f in files:
    text += open(f, encoding='utf-8').read()
extra = '，。、；：！？「」『』（）《》〈〉—–…·×÷°%‰′″“”‘’　 ·－＋＝【】〔〕'
chars = {ch for ch in text if ord(ch) > 0x2E7F or ch in extra}
chars |= {chr(c) for c in range(0x20, 0x7F)}
open(sys.argv[1], 'w', encoding='utf-8').write(''.join(sorted(chars)))
PY

python3 -m fontTools.subset "$FONT" \
  --font-number="$FACE" \
  --text-file="$CHARS" \
  --flavor=woff2 \
  --layout-features='*' \
  --no-hinting \
  --drop-tables+=DSIG \
  --output-file="$OUT"

echo "generated $OUT ($(du -h "$OUT" | cut -f1))"
