import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../../export/data/image_processing.dart';
import 'page_alignment.dart';

/// Prepares a page image for OCR. Pure Dart; runs in a background isolate.
///
/// Tesseract is most accurate when text is dark on a clean light
/// background, the lines are level and characters are roughly 20–40 px
/// tall. Each step is there because it lowers the error rate measured by
/// tool/ocr_bench. Steps:
///  1. resize so the long edge is between [minEdge] and [maxEdge]
///     (upscale small photos, downscale huge ones for speed),
///  2. grayscale, with the paper whitened and shadows evened out (the
///     "scanned" filter),
///  3. stand a page that lies on its side or on its head upright and level
///     its lines (see [PageAligner]),
///  4. erase the ruling lines of tables and forms, which make Tesseract
///     skip the whole table.
class OcrPreprocessor {
  OcrPreprocessor._();

  static const minEdge = 1800;
  static const maxEdge = 2600;

  static Uint8List process(Uint8List bytes) => prepare(bytes).bytes;

  /// Like [process], and also reports the size of the prepared image and
  /// how it was turned, which the word boxes an engine returns are
  /// measured in (see [PreparedImage.toPage]).
  ///
  /// [flipped] turns the page on its head, against what the page itself
  /// suggests: the caller's second try when the text came out unreadable.
  static PreparedImage prepare(Uint8List bytes, {bool flipped = false, OcrPrepOptions options = const OcrPrepOptions()}) {
    var image = ImageProcessing.decode(bytes);

    final longest = math.max(image.width, image.height);
    final target = longest < minEdge ? minEdge : (longest > maxEdge ? maxEdge : longest);
    if (target != longest) {
      final scale = target / longest;
      image = img.copyResize(
        image,
        width: (image.width * scale).round(),
        height: (image.height * scale).round(),
        interpolation: scale > 1 ? img.Interpolation.cubic : img.Interpolation.average,
      );
    }

    if (options.cleanPaper) {
      image = ImageProcessing.cleanDocument(image, gray: true);
    } else {
      image = img.grayscale(image);
      image = ImageProcessing.autoLevels(image);
      image = img.contrast(image, contrast: 135);
    }

    var page = _luma(image);
    var turns = 0;
    var skew = 0.0;
    if (options.deskew) {
      var alignment = PageAligner.estimate(page);
      if (alignment.sideways) {
        page = PageAligner.quarterTurn(page);
        turns = (turns + 1) % 4;
        alignment = PageAligner.estimate(page);
      }
      // A page that still looks sideways has no clear lines either way.
      if (!alignment.sideways && alignment.skewDegrees.abs() >= PageAligner.minSkew) skew = alignment.skewDegrees;
    }
    final uprightWidth = page.width, uprightHeight = page.height;
    if (skew != 0) page = PageAligner.straighten(page, skew, fill: PageAligner.paperLevel(page));
    // Before top and bottom are told apart: rules look the same both ways
    // up and would drown out the headlines.
    if (options.removeRules) PageAligner.removeRules(page);
    final upsideDown = options.headlines && PageAligner.headlineBias(page) < PageAligner.upsideDownBias;
    if (upsideDown != flipped) {
      // A half turn about the centre: the same whether it comes before or
      // after the straightening, so [PreparedImage.toPage] stays valid.
      page = LumaImage(Uint8List.fromList(page.pixels.reversed.toList()), page.width, page.height);
      turns = (turns + 2) % 4;
    }

    // PNG keeps text edges sharp (no JPEG artefacts). Level 1 = fast.
    final out = img.Image.fromBytes(width: page.width, height: page.height, bytes: page.pixels.buffer, numChannels: 1);
    return PreparedImage(
      img.encodePng(out, level: 1),
      page.width,
      page.height,
      quarterTurns: turns,
      skewDegrees: skew,
      uprightWidth: uprightWidth,
      uprightHeight: uprightHeight,
    );
  }

  /// One byte per pixel from an image whose three channels are equal.
  static LumaImage _luma(img.Image gray) {
    final rgb = gray.getBytes(order: img.ChannelOrder.rgb);
    final n = gray.width * gray.height;
    final luma = Uint8List(n);
    for (var i = 0, j = 0; i < n; i++, j += 3) {
      luma[i] = rgb[j];
    }
    return LumaImage(luma, gray.width, gray.height);
  }
}

/// Switches for the steps of [OcrPreprocessor.prepare]. The defaults are
/// what the app uses; the others exist for the benchmark in tool/ocr_bench.
class OcrPrepOptions {
  const OcrPrepOptions({this.deskew = true, this.headlines = true, this.cleanPaper = true, this.removeRules = true});

  /// The pipeline of versions up to 1.0.11.
  static const legacy = OcrPrepOptions(deskew: false, headlines: false, cleanPaper: false, removeRules: false);

  /// For a page without Bangla on it: everything but [headlines].
  static const latin = OcrPrepOptions(headlines: false);

  /// Stand a page that lies on its side upright and level its lines.
  final bool deskew;

  /// Turn a page that stands on its head by the headlines of its Bangla
  /// words. Latin text has none, so this must be off for an English page.
  final bool headlines;

  /// Whiten the paper and take out shadows with the "scanned" filter
  /// (`ImageProcessing.cleanDocument`); otherwise only levels + contrast.
  final bool cleanPaper;

  /// Erase the ruling lines of tables and forms.
  final bool removeRules;
}

/// A page image ready for OCR, its pixel size, and how it was turned to
/// get there.
class PreparedImage {
  const PreparedImage(
    this.bytes,
    this.width,
    this.height, {
    this.quarterTurns = 0,
    this.skewDegrees = 0,
    int? uprightWidth,
    int? uprightHeight,
  })  : uprightWidth = uprightWidth ?? width,
        uprightHeight = uprightHeight ?? height;

  final Uint8List bytes;
  final int width;
  final int height;

  /// Clockwise quarter turns the page was given to stand it upright.
  final int quarterTurns;

  /// Skew that was taken out after the quarter turns (see
  /// [PageAlignment.skewDegrees]); 0 when the image was not straightened.
  final double skewDegrees;

  /// Size after the quarter turns, before straightening enlarged the canvas.
  final int uprightWidth;
  final int uprightHeight;

  /// Where the pixel ([x], [y]) of this image lies on the page as it was
  /// handed in, as fractions (0..1) of the page's width and height.
  ({double x, double y}) toPage(double x, double y) {
    // Undo the straightening: back to the upright image.
    final a = skewDegrees * math.pi / 180;
    final dx = x - width / 2, dy = y - height / 2;
    final ux = (uprightWidth / 2 + dx * math.cos(a) - dy * math.sin(a)) / uprightWidth;
    final uy = (uprightHeight / 2 + dx * math.sin(a) + dy * math.cos(a)) / uprightHeight;
    // Undo the quarter turns.
    return switch (quarterTurns % 4) {
      1 => (x: uy, y: 1 - ux),
      2 => (x: 1 - ux, y: 1 - uy),
      3 => (x: 1 - uy, y: ux),
      _ => (x: ux, y: uy),
    };
  }
}
