#!/usr/bin/env python3
"""Renders the OCR benchmark pages: Bangla text with known content, photographed badly.

Needs `pillow` built with libraqm (Bangla shaping). Run from the repo root:

    python3 tool/ocr_bench/make_corpus.py <out dir>

Every page is written as `<name>.jpg` next to `<name>.gt.txt` (the text on it). Each
base page (text x font) comes in several conditions that imitate what a phone photo
does to a document: skew, shadow, poor light, a small photo, a sideways page.

The pages are synthetic, so absolute scores are better than on real photos. Use the
benchmark to compare variants of the pipeline, not to promise an accuracy.
"""
import random
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parents[2]

FONTS = {
    "hind": (str(ROOT / "assets/fonts/HindSiliguri-Regular.ttf"), 0),
    "mn": ("/System/Library/Fonts/Supplemental/Bangla MN.ttc", 0),
    "kohinoor": ("/System/Library/Fonts/KohinoorBangla.ttc", 0),
}

TEXTS = {
    # An application letter, the kind of page people scan most.
    "letter": """বরাবর
প্রধান শিক্ষক
আদর্শ উচ্চ বিদ্যালয়, ঢাকা।

বিষয়: অনুপস্থিতির জন্য ছুটি মঞ্জুরের আবেদন।

জনাব,
সবিনয় নিবেদন এই যে, আমি আপনার বিদ্যালয়ের দশম শ্রেণির একজন নিয়মিত ছাত্র। গত ১২ মার্চ থেকে ১৫ মার্চ পর্যন্ত আমি জ্বরে আক্রান্ত থাকায় বিদ্যালয়ে উপস্থিত হতে পারিনি। চিকিৎসকের পরামর্শ অনুযায়ী আমাকে সম্পূর্ণ বিশ্রামে থাকতে হয়েছে।

অতএব, আমার এই চার দিনের অনুপস্থিতি বিবেচনা করে ছুটি মঞ্জুর করার জন্য আপনার নিকট বিনীত অনুরোধ জানাচ্ছি।

বিনীত নিবেদক
আপনার একান্ত অনুগত ছাত্র
রোল নম্বর: ২৭, শাখা: ক""",
    # Running prose with conjuncts, digits and punctuation.
    "prose": """বাংলাদেশ দক্ষিণ এশিয়ার একটি নদীমাতৃক দেশ। পদ্মা, মেঘনা, যমুনা ও ব্রহ্মপুত্র এ দেশের প্রধান নদী। দেশের মোট আয়তন ১,৪৭,৫৭০ বর্গকিলোমিটার এবং রাজধানী ঢাকা। কৃষি এ দেশের অর্থনীতির অন্যতম ভিত্তি; ধান, পাট, চা ও গম এখানকার প্রধান ফসল।

১৯৭১ সালের ২৬ মার্চ স্বাধীনতা ঘোষণা করা হয় এবং দীর্ঘ নয় মাসের রক্তক্ষয়ী মুক্তিযুদ্ধের পর ১৬ ডিসেম্বর বিজয় অর্জিত হয়। একুশে ফেব্রুয়ারি আন্তর্জাতিক মাতৃভাষা দিবস হিসেবে সারা বিশ্বে পালিত হয়।

শিক্ষা মানুষের মৌলিক অধিকার। প্রাথমিক শিক্ষা সবার জন্য বাধ্যতামূলক। বিজ্ঞান ও প্রযুক্তির উন্নয়নের ফলে গ্রামাঞ্চলেও এখন ইন্টারনেট সংযোগ পৌঁছে গেছে, যা শিক্ষার্থীদের জন্য নতুন সম্ভাবনার দ্বার উন্মুক্ত করেছে।""",
    # Bangla and English mixed, like a bill or a form.
    "mixed": """বিদ্যুৎ বিল / Electricity Bill
গ্রাহকের নাম: মোঃ আব্দুল করিম
Customer No: 45871236, Meter No: DPDC-90214
বিলের মাস: জানুয়ারি ২০২৬ (January 2026)

পূর্ববর্তী রিডিং: 12450, বর্তমান রিডিং: 12695
ব্যবহৃত ইউনিট: 245 kWh
বিদ্যুৎ চার্জ: ১,৬৫৩.৭৫ টাকা
VAT (5%): ৮২.৬৯ টাকা
মোট পরিশোধযোগ্য: ১,৭৩৬.৪৪ টাকা

পরিশোধের শেষ তারিখ: ১৫ ফেব্রুয়ারি ২০২৬
Payment can be made by bKash, Nagad or at any bank branch.
বিলম্বে পরিশোধ করলে ৫% সারচার্জ প্রযোজ্য হবে।""",
}

# A ruled table: the vertical rules must not make the page look sideways.
TABLE_TITLE = "বার্ষিক পরীক্ষার ফলাফল ২০২৫"
TABLE = [
    ["ক্রমিক", "বিষয়", "পূর্ণমান", "প্রাপ্ত নম্বর"],
    ["১", "বাংলা", "১০০", "৭৮"],
    ["২", "ইংরেজি", "১০০", "৭২"],
    ["৩", "গণিত", "১০০", "৯১"],
    ["৪", "বিজ্ঞান", "১০০", "৮৫"],
    ["৫", "সমাজ", "১০০", "৬৯"],
    ["৬", "ধর্ম", "১০০", "৮৮"],
    ["", "মোট", "৬০০", "৪৮৩"],
]

# Which text is drawn in which font: the base pages.
PAGES = [("letter", "mn"), ("prose", "hind"), ("mixed", "kohinoor"), ("table", "hind")]

PAGE_W, PAGE_H = 2480, 3508  # A4 at 300 dpi
MARGIN = 260
FONT_PX = 50  # 12 pt
PAPER = (247, 244, 236)
INK = (28, 28, 34)


def wrap(text: str, font: ImageFont.FreeTypeFont, width: int) -> list[str]:
    lines = []
    for para in text.split("\n"):
        if not para.strip():
            lines.append("")
            continue
        current = ""
        for word in para.split(" "):
            trial = f"{current} {word}".strip()
            if font.getlength(trial) <= width:
                current = trial
            else:
                lines.append(current)
                current = word
        lines.append(current)
    return lines


def render_table(font: ImageFont.FreeTypeFont) -> tuple[Image.Image, str]:
    page = Image.new("RGB", (PAGE_W, PAGE_H), PAPER)
    draw = ImageDraw.Draw(page)
    draw.text((MARGIN, MARGIN), TABLE_TITLE, font=font, fill=INK)
    top, row_h = MARGIN + 180, 150
    edges = [MARGIN, MARGIN + 320, MARGIN + 1000, MARGIN + 1480, PAGE_W - MARGIN]
    for r, row in enumerate(TABLE):
        for c, cell in enumerate(row):
            draw.text((edges[c] + 40, top + r * row_h + 40), cell, font=font, fill=INK)
    for r in range(len(TABLE) + 1):
        draw.line([(edges[0], top + r * row_h), (edges[-1], top + r * row_h)], fill=INK, width=4)
    for x in edges:
        draw.line([(x, top), (x, top + len(TABLE) * row_h)], fill=INK, width=4)
    truth = "\n".join([TABLE_TITLE] + [" ".join(cell for cell in row if cell) for row in TABLE])
    return page, truth


def render(text_key: str, font_key: str) -> tuple[Image.Image, str]:
    path, index = FONTS[font_key]
    font = ImageFont.truetype(path, FONT_PX, index=index, layout_engine=ImageFont.Layout.RAQM)
    if text_key == "table":
        return render_table(font)
    page = Image.new("RGB", (PAGE_W, PAGE_H), PAPER)
    draw = ImageDraw.Draw(page)
    lines = wrap(TEXTS[text_key], font, PAGE_W - 2 * MARGIN)
    y = MARGIN
    for line in lines:
        if line:
            draw.text((MARGIN, y), line, font=font, fill=INK)
        y += int(FONT_PX * 1.75)
    return page, "\n".join(lines)


def noise(image: Image.Image, amount: int, rng: random.Random) -> Image.Image:
    grain = Image.effect_noise(image.size, amount).convert("L")
    grain = Image.merge("RGB", (grain, grain, grain))
    return Image.blend(image, grain, 0.12)


def shadow(image: Image.Image) -> Image.Image:
    """A hand/phone shadow: one corner falls to about 40% brightness."""
    w, h = image.size
    small = Image.new("L", (64, 64), 255)
    px = small.load()
    for y in range(64):
        for x in range(64):
            d = ((x - 64) ** 2 + (y - 60) ** 2) ** 0.5 / 64
            px[x, y] = int(255 * min(1.0, 0.38 + 0.62 * min(1.0, d / 0.95)))
    mask = small.resize((w, h), Image.BICUBIC).filter(ImageFilter.GaussianBlur(40))
    dark = Image.new("RGB", (w, h), (0, 0, 0))
    return Image.composite(image, dark, mask)


def skew(image: Image.Image, degrees: float) -> Image.Image:
    return image.rotate(degrees, resample=Image.BICUBIC, expand=True, fillcolor=PAPER)


def photo(image: Image.Image, long_edge: int, quality: int = 88) -> Image.Image:
    scale = long_edge / max(image.size)
    return image.resize((round(image.width * scale), round(image.height * scale)), Image.LANCZOS)


def conditions(page: Image.Image, rng: random.Random) -> dict[str, Image.Image]:
    base = photo(page, 3000)
    low = Image.eval(base, lambda v: int(60 + v * 0.55)).filter(ImageFilter.GaussianBlur(1.2))
    return {
        "clean": noise(base, 20, rng),
        "skew3": noise(skew(base, 3), 20, rng),
        "skew-8": noise(skew(base, -8), 20, rng),
        "shadow": noise(shadow(base), 25, rng),
        "lowlight": noise(low, 45, rng),
        "small": noise(photo(page, 1300).filter(ImageFilter.GaussianBlur(0.6)), 20, rng),
        "rot90": noise(base.transpose(Image.ROTATE_270), 20, rng),  # top of the page points right
        "rot180": noise(base.transpose(Image.ROTATE_180), 20, rng),
        "skewshadow": noise(shadow(skew(base, 5)), 25, rng),
    }


def main() -> None:
    out = Path(sys.argv[1])
    out.mkdir(parents=True, exist_ok=True)
    rng = random.Random(7)
    for text_key, font_key in PAGES:
        page, truth = render(text_key, font_key)
        for name, image in conditions(page, rng).items():
            stem = f"{text_key}_{name}"
            image.save(out / f"{stem}.jpg", quality=88)
            (out / f"{stem}.gt.txt").write_text(truth, encoding="utf-8")
    print(f"{len(list(out.glob('*.jpg')))} pages in {out}")


if __name__ == "__main__":
    main()
