// Part of the OCR benchmark (see tool/ocr_bench/README.md): runs the app's
// own OCR pre-processing over the benchmark pages, so the scores measure the
// code that ships. Started by run.sh as
//
//   BENCH_IN=<corpus> BENCH_OUT=<dir> flutter test tool/ocr_bench/prepare_test.dart
//
// For every `<name>.jpg` it writes `<variant>/<name>.png`. Without BENCH_IN
// it does nothing, so a plain `flutter test tool/` stays green.
import 'dart:io';

import 'package:banglascanner/features/ocr/data/ocr_preprocessor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// The pipelines to compare. `shipped` is what the app does.
final variants = <String, OcrPrepOptions>{
  'shipped': const OcrPrepOptions(),
  'legacy': OcrPrepOptions.legacy,
  'no-deskew': const OcrPrepOptions(deskew: false),
  'no-clean': const OcrPrepOptions(cleanPaper: false),
  'no-rules': const OcrPrepOptions(removeRules: false),
};

void main() {
  final input = Platform.environment['BENCH_IN'];
  final output = Platform.environment['BENCH_OUT'];
  final only = Platform.environment['BENCH_VARIANTS']?.split(',').toSet();

  test('prepare benchmark pages', () {
    if (input == null || output == null) return;
    final pages = Directory(input).listSync().whereType<File>().where((f) => f.path.endsWith('.jpg')).toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final entry in variants.entries) {
      if (only != null && !only.contains(entry.key)) continue;
      final dir = Directory(p.join(output, entry.key))..createSync(recursive: true);
      final watch = Stopwatch()..start();
      for (final page in pages) {
        final prepared = OcrPreprocessor.prepare(page.readAsBytesSync(), options: entry.value);
        File(p.join(dir.path, '${p.basenameWithoutExtension(page.path)}.png')).writeAsBytesSync(prepared.bytes);
      }
      // ignore: avoid_print
      print('${entry.key}: ${(watch.elapsedMilliseconds / pages.length).round()} ms/page (host CPU)');
    }
  }, timeout: Timeout.none);
}
