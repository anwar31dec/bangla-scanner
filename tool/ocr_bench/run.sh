#!/usr/bin/env bash
# OCR benchmark: see tool/ocr_bench/README.md.
#   tool/ocr_bench/run.sh <work dir> [tessdata dir] [variants, comma separated]
set -euo pipefail
cd "$(dirname "$0")/../.."
WORK=${1:?work dir}
TESSDATA=${2:-}
VARIANTS=${3:-}

if [ -z "$TESSDATA" ]; then
  # The models the app ships.
  TESSDATA="$WORK/models/app"
  mkdir -p "$TESSDATA"
  for lang in ben eng; do gunzip -c "assets/tessdata/$lang.traineddata.gz" > "$TESSDATA/$lang.traineddata"; done
fi

[ -d "$WORK/corpus" ] || python3 tool/ocr_bench/make_corpus.py "$WORK/corpus"
BENCH_IN="$WORK/corpus" BENCH_OUT="$WORK/prepared" BENCH_VARIANTS="$VARIANTS" \
  flutter test tool/ocr_bench/prepare_test.dart 2>&1 | grep -E 'ms/page|Some tests failed|Error|error:' || true

for dir in "$WORK"/prepared/*/; do
  name=$(basename "$dir")
  if [ -n "$VARIANTS" ] && [[ ",$VARIANTS," != *",$name,"* ]]; then continue; fi
  python3 tool/ocr_bench/score.py "$WORK/corpus" "$dir" "$TESSDATA" "$name / $(basename "$TESSDATA")"
done
