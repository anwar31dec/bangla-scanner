import 'dart:math' as math;
import 'dart:typed_data';

/// A grayscale image as one byte per pixel, row by row.
class LumaImage {
  LumaImage(this.pixels, this.width, this.height) : assert(pixels.length == width * height);

  final Uint8List pixels;
  final int width;
  final int height;
}

/// How the text of a page lies in its image.
class PageAlignment {
  const PageAlignment({this.skewDegrees = 0, this.sideways = false});

  static const straight = PageAlignment();

  /// Slope of the text lines: positive when they run downhill to the right
  /// (the page is turned clockwise). Zero when no clear lines were found.
  final double skewDegrees;

  /// The lines run from top to bottom: the page lies on its side. Which
  /// side is not known.
  final bool sideways;
}

/// Finds the skew of a page and straightens it. Pure Dart; meant to run in
/// a background isolate.
///
/// Tesseract reads Bangla badly from tilted lines: at 3° about one character
/// in nine is wrong, at 8° nearly all of them (measured with
/// tool/ocr_bench). The skew is found with the projection profile method:
/// the ink pixels are counted per row for a range of trial angles. When the
/// rows line up with the text, ink piles up in the text lines and the gaps
/// between them are empty, which makes the sum of the squared counts
/// largest.
class PageAligner {
  PageAligner._();

  /// Largest skew looked for, in degrees either way.
  static const maxSkew = 15.0;

  /// Skews below this are left alone: turning the image blurs it slightly
  /// and Tesseract copes with a fraction of a degree.
  static const minSkew = 0.3;

  /// Long edge of the reduced image the angle is measured on. A line of
  /// 12 pt text on an A4 page is still about 10 px tall at this size.
  static const _analysisEdge = 800;

  /// At most this many ink pixels are used (evenly thinned out).
  static const _maxPoints = 40000;

  /// How much the best trial angle must stand out from the typical one
  /// before it is believed. A photo without text lines has no such peak.
  static const _minPeak = 1.3;

  /// How much stronger the columns must be than the rows before the page
  /// counts as lying on its side.
  static const _sidewaysRatio = 1.25;

  /// A [headlineBias] below this means the page stands on its head. Bangla
  /// pages measure 1.2–2.0 upright and 0.5–0.8 upside down; English text has
  /// no headline and stays between 0.85 and 1.1 either way.
  static const upsideDownBias = 0.82;

  static PageAlignment estimate(LumaImage image) {
    final points = _inkPoints(image);
    if (points.count < 200) return PageAlignment.straight;

    final rows = _bestAngle(points.xs, points.ys, points.count, points.diagonal);
    // The same search over the columns: x and y swapped.
    final columns = _bestAngle(points.ys, points.xs, points.count, points.diagonal);
    if (columns.peak >= _minPeak && columns.score > rows.score * _sidewaysRatio) {
      return const PageAlignment(sideways: true);
    }
    if (rows.peak < _minPeak) return PageAlignment.straight;
    return PageAlignment(skewDegrees: rows.degrees);
  }

  /// Turns [image] so that lines sloping by [skewDegrees] (see
  /// [PageAlignment.skewDegrees]) come out level. The canvas grows to hold
  /// the whole page; the new corners are filled with [fill].
  static LumaImage straighten(LumaImage image, double skewDegrees, {int fill = 255}) {
    final w = image.width, h = image.height;
    final a = skewDegrees * math.pi / 180;
    final cos = math.cos(a), sin = math.sin(a);
    final ow = (w * cos.abs() + h * sin.abs()).ceil(), oh = (w * sin.abs() + h * cos.abs()).ceil();
    final src = image.pixels;
    final out = Uint8List(ow * oh);
    final cx = w / 2, cy = h / 2, ocx = ow / 2, ocy = oh / 2;

    for (var y = 0; y < oh; y++) {
      final dy = y + 0.5 - ocy;
      // Position in the source of the first pixel of this row; one step to
      // the right in the output is (cos, sin) in the source.
      var sx = cx + (0.5 - ocx) * cos - dy * sin - 0.5;
      var sy = cy + (0.5 - ocx) * sin + dy * cos - 0.5;
      var o = y * ow;
      for (var x = 0; x < ow; x++, o++, sx += cos, sy += sin) {
        final x0 = sx.floor(), y0 = sy.floor();
        if (x0 < 0 || y0 < 0 || x0 >= w - 1 || y0 >= h - 1) {
          out[o] = fill;
          continue;
        }
        final fx = sx - x0, fy = sy - y0;
        final i = y0 * w + x0;
        final top = src[i] + (src[i + 1] - src[i]) * fx;
        final bottom = src[i + w] + (src[i + w + 1] - src[i + w]) * fx;
        out[o] = (top + (bottom - top) * fy).round();
      }
    }
    return LumaImage(out, ow, oh);
  }

  /// Turns [image] clockwise by a quarter turn.
  static LumaImage quarterTurn(LumaImage image) {
    final w = image.width, h = image.height;
    final src = image.pixels;
    final out = Uint8List(w * h);
    for (var y = 0; y < w; y++) {
      for (var x = 0; x < h; x++) {
        out[y * h + x] = src[(h - 1 - x) * w + y];
      }
    }
    return LumaImage(out, h, w);
  }

  /// Tells an upright page from one standing on its head, for a page whose
  /// lines are level: above 1 when it looks upright, below 1 when it looks
  /// upside down, near 1 when there is nothing to go by.
  ///
  /// Bangla words hang from a headline (the matra): going down the page,
  /// the ink of a line of text starts abruptly at the headline and thins out
  /// gradually towards the bottom of the letters. The row-by-row amount of
  /// ink therefore jumps up more sharply than it falls. The page is looked
  /// at in vertical strips, so a remaining fraction of a degree of skew does
  /// not smear the headline over several rows.
  static double headlineBias(LumaImage image, {int strips = 8}) {
    final w = image.width, h = image.height;
    final px = image.pixels;
    final paper = paperLevel(image);
    final stripWidth = w ~/ strips;
    if (stripWidth < 8 || h < 8) return 1;
    final profile = Int32List(h);
    var rise = 0.0, fall = 0.0;
    for (var s = 0; s < strips; s++) {
      final x0 = s * stripWidth, x1 = x0 + stripWidth;
      for (var y = 0; y < h; y++) {
        var ink = 0;
        final row = y * w;
        for (var x = x0; x < x1; x++) {
          final d = paper - px[row + x];
          if (d > 0) ink += d;
        }
        profile[y] = ink;
      }
      for (var y = 1; y < h; y++) {
        final d = (profile[y] - profile[y - 1]).toDouble();
        if (d > 0) {
          rise += d * d;
        } else {
          fall += d * d;
        }
      }
    }
    if (rise == 0 || fall == 0) return 1;
    return rise / fall;
  }

  /// Erases, in place, the ruling lines of tables and forms from a page
  /// whose lines are level (or stand upright). Returns how many were found.
  ///
  /// Tesseract takes a ruled table for a picture and skips everything in
  /// it: a marksheet comes back empty. Without the rules it reads the cells.
  ///
  /// A rule is a long, thin, unbroken dark run with bare paper on both
  /// sides. The headline of a Bangla word is long, thin and unbroken too,
  /// but has its letters hanging on one side, so it stays.
  static int removeRules(LumaImage image) {
    final w = image.width, h = image.height;
    final paper = paperLevel(image);
    // Generous: after a blurry photo a hairline is grey, not black.
    final ink = (paper * 0.75).round();
    final minLength = (math.max(w, h) * _minRuleLength).round();
    var found = 0;

    // One pass along the rows and one along the columns; (a, b) is a pixel
    // `a` steps along a line and `b` lines down, whichever way lines run.
    // Each pass works on its own copy: erasing the horizontal rules first
    // would chop the vertical ones into pieces too short to recognize.
    final passes = <Uint8List>[];
    for (final horizontal in [true, false]) {
      final px = Uint8List.fromList(image.pixels);
      passes.add(px);
      final length = horizontal ? w : h, lines = horizontal ? h : w;
      final along = horizontal ? 1 : w, across = horizontal ? w : 1;

      // Share of ink in the stretch [from, to) of line [b].
      double inkShare(int b, int from, int to) {
        var n = 0;
        for (var a = from, i = b * across + from * along; a < to; a++, i += along) {
          if (px[i] < ink) n++;
        }
        return n / (to - from);
      }

      // Whether the [_ruleClearance] lines from [first] on are bare paper.
      bool bare(int first, int from, int to) {
        final a = math.max(0, first), b = math.min(lines, first + _ruleClearance);
        if (b <= a) return true; // off the page
        var share = 0.0;
        for (var line = a; line < b; line++) {
          share += inkShare(line, from, to);
        }
        return share / (b - a) < 0.06;
      }

      for (var b = 0; b < lines; b++) {
        var a = 0;
        while (a < length) {
          if (px[b * across + a * along] >= ink) {
            a++;
            continue;
          }
          final from = a;
          while (a < length && px[b * across + a * along] < ink) {
            a++;
          }
          if (a - from < minLength) continue;

          // How many lines thick the run is (this is its first one: the
          // lines before it were looked at already).
          var thick = 1;
          while (thick <= _maxRuleThickness && b + thick < lines && inkShare(b + thick, from, a) >= 0.7) {
            thick++;
          }
          if (thick > _maxRuleThickness) continue; // a filled shape, not a rule
          if (!bare(b - 2 - _ruleClearance, from, a) || !bare(b + thick + 2, from, a)) continue;

          found++;
          final a0 = math.max(0, from - 1), a1 = math.min(length, a + 1);
          for (var line = math.max(0, b - 1); line < math.min(lines, b + thick + 1); line++) {
            for (var i = line * across + a0 * along, n = a1 - a0; n > 0; n--, i += along) {
              px[i] = paper;
            }
          }
        }
      }
    }
    // Erasing only ever brightens: the brighter of the two copies has the
    // rules of both directions gone.
    final out = image.pixels, rows = passes[0], columns = passes[1];
    for (var i = 0; i < out.length; i++) {
      out[i] = math.max(rows[i], columns[i]);
    }
    return found;
  }

  /// Shortest run taken for a rule, as a share of the long edge of the
  /// page (about 12 mm on A4). Shorter ones may be strokes of large letters.
  static const _minRuleLength = 0.045;

  /// Thickest rule, in pixels of a page prepared for OCR (about 1 mm).
  static const _maxRuleThickness = 10;

  /// How far on both sides of a rule the paper must be bare, in pixels.
  static const _ruleClearance = 8;

  /// Brightness of the bare paper: the level 80% of the pixels stay under.
  static int paperLevel(LumaImage image) {
    final histogram = Int32List(256);
    final px = image.pixels;
    // Every 7th pixel is plenty for a histogram.
    var n = 0;
    for (var i = 0; i < px.length; i += 7, n++) {
      histogram[px[i]]++;
    }
    var acc = 0;
    for (var v = 0; v < 256; v++) {
      acc += histogram[v];
      if (acc >= n * 0.8) return v;
    }
    return 255;
  }

  /// The dark pixels of a reduced copy of [image]: each block of the image
  /// is averaged, and a block counts as ink when it is clearly darker than
  /// its neighbourhood (so a shadow across the page is not ink).
  static ({Int32List xs, Int32List ys, int count, int diagonal}) _inkPoints(LumaImage image) {
    final f = math.max(1, (math.max(image.width, image.height) / _analysisEdge).ceil());
    final w = image.width ~/ f, h = image.height ~/ f;
    if (w < 16 || h < 16) return (xs: Int32List(0), ys: Int32List(0), count: 0, diagonal: 0);

    final src = image.pixels;
    final small = Uint8List(w * h);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        var sum = 0;
        for (var by = 0; by < f; by++) {
          final row = (y * f + by) * image.width + x * f;
          for (var bx = 0; bx < f; bx++) {
            sum += src[row + bx];
          }
        }
        small[y * w + x] = sum ~/ (f * f);
      }
    }

    // Integral image for the neighbourhood means.
    final iw = w + 1;
    final integral = Uint32List(iw * (h + 1));
    for (var y = 0; y < h; y++) {
      var rowSum = 0;
      for (var x = 0; x < w; x++) {
        rowSum += small[y * w + x];
        integral[(y + 1) * iw + x + 1] = integral[y * iw + x + 1] + rowSum;
      }
    }

    final half = math.max(6, math.max(w, h) ~/ 40);
    final xs = <int>[], ys = <int>[];
    for (var y = 0; y < h; y++) {
      final y0 = math.max(0, y - half), y1 = math.min(h - 1, y + half);
      for (var x = 0; x < w; x++) {
        final x0 = math.max(0, x - half), x1 = math.min(w - 1, x + half);
        final count = (x1 - x0 + 1) * (y1 - y0 + 1);
        final sum = integral[(y1 + 1) * iw + x1 + 1] - integral[y0 * iw + x1 + 1] - integral[(y1 + 1) * iw + x0] + integral[y0 * iw + x0];
        // Strictly darker: on an evenly black image nothing is ink.
        if (small[y * w + x] * count < sum * 0.85) {
          xs.add(x);
          ys.add(y);
        }
      }
    }

    final step = math.max(1, (xs.length / _maxPoints).ceil());
    final n = (xs.length / step).ceil();
    final outX = Int32List(n), outY = Int32List(n);
    for (var i = 0, j = 0; i < xs.length; i += step, j++) {
      outX[j] = xs[i];
      outY[j] = ys[i];
    }
    return (xs: outX, ys: outY, count: n, diagonal: math.sqrt(w * w + h * h).ceil());
  }

  /// The trial angle whose rows hold the ink most unevenly, how strong that
  /// is (`score`) and how much it stands out from the other angles (`peak`).
  static ({double degrees, double score, double peak}) _bestAngle(Int32List xs, Int32List ys, int n, int diagonal) {
    final bins = Int32List(2 * diagonal + 3);

    double score(double degrees) {
      final a = degrees * math.pi / 180;
      final cos = math.cos(a), sin = math.sin(a);
      bins.fillRange(0, bins.length, 0);
      for (var i = 0; i < n; i++) {
        bins[(ys[i] * cos - xs[i] * sin).round() + diagonal + 1]++;
      }
      var sum = 0.0;
      for (final b in bins) {
        sum += b * b;
      }
      return sum;
    }

    // Whole degrees first, then tenths around the best one.
    final coarse = <double>[];
    var best = 0.0, bestScore = -1.0;
    for (var d = -maxSkew; d <= maxSkew; d += 1) {
      final s = score(d);
      coarse.add(s);
      if (s > bestScore) {
        bestScore = s;
        best = d;
      }
    }
    final coarseBest = best;
    for (var d = coarseBest - 0.9; d <= coarseBest + 0.9; d += 0.1) {
      final s = score(d);
      if (s > bestScore) {
        bestScore = s;
        best = d;
      }
    }
    coarse.sort();
    final median = coarse[coarse.length ~/ 2];
    return (degrees: best.clamp(-maxSkew, maxSkew), score: bestScore, peak: median > 0 ? bestScore / median : 0);
  }
}
