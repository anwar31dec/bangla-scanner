import 'dart:io';
import 'dart:typed_data';

import 'package:banglascanner/core/models/enums.dart';
import 'package:banglascanner/features/ocr/data/ocr_engine.dart';
import 'package:banglascanner/features/ocr/data/ocr_preprocessor.dart';
import 'package:banglascanner/features/ocr/data/ocr_result.dart';
import 'package:banglascanner/features/ocr/data/page_alignment.dart';
import 'package:banglascanner/features/ocr/data/page_ocr.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

/// White page with "lines of text" the way Bangla looks from afar: a solid
/// headline with broken strokes hanging below it.
LumaImage _textPage({int width = 900, int height = 1200}) {
  final px = Uint8List(width * height)..fillRange(0, width * height, 245);
  for (var top = 80; top + 30 < height - 80; top += 60) {
    for (var x = 90; x < width - 90; x++) {
      final inWord = (x ~/ 70).isEven || x % 70 < 50;
      if (!inWord) continue;
      for (var y = 0; y < 3; y++) {
        px[(top + y) * width + x] = 30; // headline
      }
      if (x % 9 < 4) {
        final depth = 12 + (x * 7 % 14); // strokes of uneven length
        for (var y = 3; y < depth; y++) {
          px[(top + y) * width + x] = 30;
        }
      }
    }
  }
  return LumaImage(px, width, height);
}

LumaImage _flip(LumaImage page) => LumaImage(Uint8List.fromList(page.pixels.reversed.toList()), page.width, page.height);

Uint8List _jpeg(LumaImage page) => img.encodeJpg(
      img.Image.fromBytes(width: page.width, height: page.height, bytes: page.pixels.buffer, numChannels: 1).convert(numChannels: 3),
      quality: 92,
    );

/// Answers with the confidences in [script], one per call.
class _ScriptedEngine implements OcrEngine {
  _ScriptedEngine(this.script);

  final List<double?> script;
  var calls = 0;

  @override
  Future<RecognizedPage> recognize(String imagePath, OcrLanguage language) async {
    final size = img.decodePng(File(imagePath).readAsBytesSync())!;
    final confidence = script[calls++];
    return RecognizedPage(
      text: 'try $calls',
      confidence: confidence,
      words: [OcrWord('w', left: 0, top: 0, right: size.width / 2, bottom: size.height / 10)],
    );
  }
}

void main() {
  group('PageAligner', () {
    test('a level page has no skew', () {
      final alignment = PageAligner.estimate(_textPage());
      expect(alignment.sideways, isFalse);
      expect(alignment.skewDegrees.abs(), lessThan(PageAligner.minSkew));
    });

    test('measures the slope of tilted lines, either way', () {
      for (final degrees in [-9.0, -2.0, 4.0, 12.0]) {
        // Straightening by the opposite angle tilts a level page by [degrees].
        final tilted = PageAligner.straighten(_textPage(), -degrees, fill: 245);
        expect(PageAligner.estimate(tilted).skewDegrees, closeTo(degrees, 0.3), reason: '$degrees°');
      }
    });

    test('straightening a tilted page makes it level again', () {
      final tilted = PageAligner.straighten(_textPage(), -6, fill: 245);
      final level = PageAligner.straighten(tilted, PageAligner.estimate(tilted).skewDegrees, fill: 245);
      expect(PageAligner.estimate(level).skewDegrees.abs(), lessThan(PageAligner.minSkew));
      // The canvas grows to keep the corners of the page.
      expect(tilted.width, greaterThan(900));
      expect(tilted.height, greaterThan(1200));
      expect(tilted.pixels.first, 245);
    });

    test('sees a page lying on its side', () {
      final sideways = PageAligner.quarterTurn(_textPage());
      expect((sideways.width, sideways.height), (1200, 900));
      expect(PageAligner.estimate(sideways).sideways, isTrue);
    });

    test('a page without lines is left alone', () {
      final blank = LumaImage(Uint8List(600 * 800)..fillRange(0, 600 * 800, 240), 600, 800);
      expect(PageAligner.estimate(blank).skewDegrees, 0);
      expect(PageAligner.headlineBias(blank), 1);
      // Evenly black (a photo of the lens cap): nothing is darker than its
      // surroundings, so nothing counts as ink.
      final black = PageAligner.estimate(LumaImage(Uint8List(800 * 600), 800, 600));
      expect((black.sideways, black.skewDegrees), (false, 0.0));

      // Speckles everywhere: ink, but no direction.
      var seed = 7;
      final noise = Uint8List(600 * 800);
      for (var i = 0; i < noise.length; i++) {
        seed = (seed * 1103515245 + 12345) & 0x7fffffff;
        noise[i] = seed % 11 == 0 ? 30 : 240;
      }
      final alignment = PageAligner.estimate(LumaImage(noise, 600, 800));
      expect(alignment.sideways, isFalse);
      expect(alignment.skewDegrees, 0);
    });

    test('erases the rules of a table but not the headlines of words', () {
      final page = _textPage();
      final before = Uint8List.fromList(page.pixels);
      expect(PageAligner.removeRules(page), 0);
      expect(page.pixels, before);
      // The same the other way up, and with the page on its side.
      expect(PageAligner.removeRules(_flip(_textPage())), 0);
      expect(PageAligner.removeRules(PageAligner.quarterTurn(_textPage())), 0);

      // A grid drawn between the lines of text: 3 px rules, both ways.
      final w = page.width, h = page.height;
      final ruled = LumaImage(Uint8List.fromList(before), w, h);
      for (var y = 50; y < h - 60; y += 60) {
        for (var x = 40; x < w - 40; x++) {
          ruled.pixels.fillRange((y + 0) * w + x, (y + 0) * w + x + 1, 20);
          ruled.pixels[(y + 1) * w + x] = 20;
          ruled.pixels[(y + 2) * w + x] = 20;
        }
      }
      for (final x in [40, w - 43]) {
        for (var y = 50; y < h - 60; y++) {
          ruled.pixels.fillRange(y * w + x, y * w + x + 3, 20);
        }
      }
      expect(PageAligner.removeRules(ruled), greaterThan(10));
      // Rules gone, text untouched.
      expect(ruled.pixels[51 * w + 400], 245);
      expect(ruled.pixels[600 * w + 41], 245);
      var changed = 0;
      for (var i = 0; i < before.length; i++) {
        if (before[i] == 30 && ruled.pixels[i] != 30) changed++;
      }
      expect(changed, 0);
    });

    test('tells an upright page from one on its head by the headline', () {
      final page = _textPage();
      expect(PageAligner.headlineBias(page), greaterThan(1.2));
      expect(PageAligner.headlineBias(_flip(page)), lessThan(PageAligner.upsideDownBias));
    });
  });

  group('OcrPreprocessor alignment', () {
    test('levels a tilted page and remembers the way back', () {
      final tilted = PageAligner.straighten(_textPage(), -7, fill: 245);
      final prepared = OcrPreprocessor.prepare(_jpeg(tilted));
      expect(prepared.quarterTurns, 0);
      expect(prepared.skewDegrees, closeTo(7, 0.4));
      expect(prepared.width, greaterThan(prepared.uprightWidth));

      // The middle stays the middle; the top-left corner of the tilted page
      // lies inside the (larger) straightened image.
      final centre = prepared.toPage(prepared.width / 2, prepared.height / 2);
      expect(centre.x, closeTo(0.5, 1e-9));
      expect(centre.y, closeTo(0.5, 1e-9));
      final corner = prepared.toPage(0, 0);
      expect(corner.x < 0 || corner.y < 0, isTrue);
    });

    test('stands a page on its head or on its side upright', () {
      final upsideDown = OcrPreprocessor.prepare(_jpeg(_flip(_textPage())));
      expect(upsideDown.quarterTurns, 2);
      final corner = upsideDown.toPage(0, 0);
      expect((corner.x, corner.y), (1.0, 1.0));

      // Turned clockwise once: three more turns bring it back.
      final sideways = OcrPreprocessor.prepare(_jpeg(PageAligner.quarterTurn(_textPage())));
      expect(sideways.quarterTurns, 3);
      expect(sideways.width, lessThan(sideways.height));
      // The top-left of the upright image is the bottom-left... of a page
      // turned clockwise three times: its top-right corner.
      final c = sideways.toPage(0, 0);
      expect((c.x, c.y), (1.0, 0.0));
    });

    test('the legacy options leave the page as it lies', () {
      final prepared = OcrPreprocessor.prepare(_jpeg(_flip(_textPage())), options: OcrPrepOptions.legacy);
      expect(prepared.quarterTurns, 0);
      expect(prepared.skewDegrees, 0);
    });

    test('without headlines to go by a page is not flipped', () {
      final prepared = OcrPreprocessor.prepare(_jpeg(_flip(_textPage())), options: OcrPrepOptions.latin);
      expect(prepared.quarterTurns, 0);
    });

    test('flipped reads the page the other way up', () {
      expect(OcrPreprocessor.prepare(_jpeg(_textPage()), flipped: true).quarterTurns, 2);
      expect(OcrPreprocessor.prepare(_jpeg(_flip(_textPage())), flipped: true).quarterTurns, 0);
    });
  });

  group('PageOcr second try', () {
    late Directory tmp;
    late String page;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('bs_align');
      page = (File(p.join(tmp.path, 'page.jpg'))..writeAsBytesSync(_jpeg(_textPage()))).path;
    });

    tearDown(() => tmp.delete(recursive: true));

    test('a confident reading is kept', () async {
      final engine = _ScriptedEngine([88]);
      final pages = await PageOcr(engine, tmp).run([page], OcrLanguage.bangla);
      expect(engine.calls, 1);
      expect(pages.single.words.single, const OcrWord('w', left: 0, top: 0, right: 0.5, bottom: 0.1));
    });

    test('gibberish is read again the other way up, and the better one kept', () async {
      final engine = _ScriptedEngine([35, 90]);
      final pages = await PageOcr(engine, tmp).run([page], OcrLanguage.bangla);
      expect(engine.calls, 2);
      expect(pages.single.text, 'try 2');
      // The box was found on the flipped image: it lies at the other end of the page.
      final word = pages.single.words.single;
      expect((word.left, word.top, word.right, word.bottom), (0.5, 0.9, 1.0, 1.0));
    });

    test('the first reading stays when the second is no better', () async {
      final engine = _ScriptedEngine([35, 20]);
      final pages = await PageOcr(engine, tmp).run([page], OcrLanguage.bangla);
      expect(engine.calls, 2);
      expect(pages.single.text, 'try 1');
      expect(pages.single.words.single.left, 0);
    });

    test('an engine without confidence is asked once', () async {
      final engine = _ScriptedEngine([null]);
      await PageOcr(engine, tmp).run([page], OcrLanguage.english);
      expect(engine.calls, 1);
    });
  });
}
