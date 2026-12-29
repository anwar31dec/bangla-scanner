# OCR benchmark

Measures how well the Bangla OCR reads a page, so a change to the pipeline is kept
because a number went down and not because it sounds right.

```bash
tool/ocr_bench/run.sh /tmp/ocr_bench                      # the models the app ships
tool/ocr_bench/run.sh /tmp/ocr_bench <tessdata dir>       # other models (e.g. tessdata_best)
tool/ocr_bench/run.sh /tmp/ocr_bench "" shipped,legacy    # only some variants
```

Needs the `tesseract` command line tool (`brew install tesseract`) and Python with
`pillow` built with libraqm. The work directory keeps the pages; delete it after
changing `make_corpus.py`.

## How it works

1. `make_corpus.py` renders pages with known text (a letter, prose, a Bangla + English
   bill, a ruled table) and spoils each the way a phone photo does: skew, shadow, poor
   light, a small photo, a page on its side or on its head.
2. `prepare_test.dart` runs **the app's own** `OcrPreprocessor` over them, once per
   variant (`shipped` is what the app does; the others switch one step off; `legacy`
   is the pipeline up to 1.0.11).
3. `score.py` runs Tesseract with the app's arguments and compares the text with the
   truth: character error rate for the text pages, share of cells missed for the table.

## Results (app models: tessdata_fast `ben`, `ben+eng` for the bill)

Error in %, lower is better.

| Condition | Text, 1.0.11 | Text, now | Table, 1.0.11 | Table, now |
| --- | ---: | ---: | ---: | ---: |
| clean | 1.6 | 1.6 | 94 | 42 |
| poor light | 1.2 | 1.6 | 92 | 33 |
| shadow | 1.2 | 1.7 | 94 | 42 |
| small photo | 1.8 | 1.2 | 94 | 17 |
| tilted 3° | 11.7 | 3.9 | 100 | 25 |
| tilted 8° | 87.7 | 1.9 | 100 | 19 |
| tilted 5° + shadow | 50.3 | 6.4 | 92 | 22 |
| on its side | 1.4 | 1.6 | 100 | 22 |
| upside down | 88.3 | 2.0 | 100 | 25 |
| **all** | **27.2** | **2.4** | **96** | **28** |

With `tessdata_best` (`ben` 11 MB instead of 0.86 MB, about twice the recognition
time) the new pipeline reaches 1.0 on text and 22 on the table.

## What the numbers do not say

- The pages are synthetic: clean fonts, flat paper. Real photos score worse; use the
  benchmark to compare variants, not to promise an accuracy. Real scans with typed-up
  truth can be dropped into the corpus folder as `<text>_<condition>.jpg` +
  `<text>_<condition>.gt.txt`.
- It runs Tesseract 5 on the Mac. The app runs the Tesseract of its plugins (see
  `packages/flutter_tesseract_ocr`), with the same models; numbers on a phone can differ.
- The second try for a page that reads as gibberish (`PageOcr`) is not part of it.
