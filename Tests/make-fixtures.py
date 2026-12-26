"""Generate the small EPUBs used by LockReader. All content is original test data."""
import json
import struct
import zipfile
import zlib
from pathlib import Path

ROOT = Path(__file__).with_name("Fixtures")
ROOT.mkdir(exist_ok=True)
NS = 'xmlns="http://www.w3.org/1999/xhtml"'
CONTAINER = """<?xml version="1.0"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
<rootfiles><rootfile full-path="OPS/book.opf" media-type="application/oebps-package+xml"/></rootfiles>
</container>"""
DRM = """<encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
<EncryptedData xmlns="http://www.w3.org/2001/04/xmlenc#">
<EncryptionMethod Algorithm="http://www.w3.org/2001/04/xmlenc#aes128-cbc"/>
<CipherData><CipherReference URI="OPS/chapter1.xhtml"/></CipherData>
</EncryptedData></encryption>"""
FONT = DRM.replace("http://www.w3.org/2001/04/xmlenc#aes128-cbc",
                   "http://www.idpf.org/2008/embedding").replace("chapter1.xhtml", "test.otf")


def png(width=112, height=64):
    def chunk(name, data):
        return struct.pack(">I", len(data)) + name + data + struct.pack(">I", zlib.crc32(name + data))

    pixels = b"".join(b"\0" + bytes([60, 125, 169] * (width // 2) + [234, 178, 92] * (width // 2))
                      for _ in range(height))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">2I5B", width, height, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(pixels)) + chunk(b"IEND", b""))


def write(archive, name, contents, compressed=True):
    info = zipfile.ZipInfo(name, date_time=(2024, 1, 1, 0, 0, 0))
    info.compress_type = zipfile.ZIP_DEFLATED if compressed else zipfile.ZIP_STORED
    archive.writestr(info, contents)


def book(filename, chapters, paragraphs, encryption=None, unsafe_path=None, split_chapter=False):
    manifest = ['<item id="picture" href="picture.png" media-type="image/png"/>']
    if split_chapter:
        manifest.append('<item id="wide" href="wide.png" media-type="image/png"/>')
    if encryption == FONT:
        manifest.append('<item id="font" href="test.otf" media-type="font/otf"/>')
    legacy = encryption == FONT
    manifest.append('<item id="toc" href="toc.ncx" media-type="application/x-dtbncx+xml"/>' if legacy
                    else '<item id="toc" href="toc.xhtml" media-type="application/xhtml+xml" properties="nav"/>')
    toc_attr = ' toc="toc"' if legacy else ''
    spine = []
    for chapter in range(1, chapters + 1):
        manifest.append(f'<item id="ch{chapter}" href="chapter{chapter}.xhtml" media-type="application/xhtml+xml"/>')
        spine.append(f'<itemref idref="ch{chapter}"/>')
    package = f"""<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
<metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="id">urn:lockreader:{filename}</dc:identifier>
<dc:title>文字組みテスト</dc:title><dc:language>ja</dc:language><meta property="dcterms:modified">2024-01-01T00:00:00Z</meta>
</metadata><manifest>{''.join(manifest)}</manifest><spine page-progression-direction="rtl"{toc_attr}>{''.join(spine)}</spine></package>"""
    with zipfile.ZipFile(ROOT / filename, "w") as archive:
        write(archive, "mimetype", "application/epub+zip", compressed=False)
        write(archive, "META-INF/container.xml", CONTAINER)
        write(archive, "OPS/book.opf", package)
        if legacy:
            write(archive, "OPS/toc.ncx", '<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/">'
                  '<navMap><navPoint><navLabel><text>旧版の章</text></navLabel>'
                  '<content src="chapter1.xhtml#section-1"/></navPoint></navMap></ncx>')
        else:
            links = ''.join(f'<li><a href="chapter{i}.xhtml">目次の章 {i}</a></li>'
                            for i in range(1, chapters + 1))
            if split_chapter:
                links = '<li><a href="chapter1.xhtml">Opening</a></li><li><a href="chapter5.xhtml">Closing</a></li>'
            else:
                links += '<li><a href="chapter1.xhtml#section-1">同じファイル内の別の章</a></li>'
            write(archive, "OPS/toc.xhtml", f'<html {NS} xmlns:epub="http://www.idpf.org/2007/ops">'
                  f'<head><title>目次</title></head><body><nav epub:type="toc"><ol>{links}</ol></nav></body></html>')
        write(archive, "OPS/picture.png", png())
        if split_chapter:
            write(archive, "OPS/wide.png", png(160, 48))
        if encryption:
            write(archive, "META-INF/encryption.xml", encryption)
        if encryption == FONT:
            write(archive, "OPS/test.otf", b"placeholder obfuscated font ignored by the reader")
        if unsafe_path:
            write(archive, unsafe_path, "test")
        for chapter in range(1, chapters + 1):
            if split_chapter:
                body = {
                    1: '<p>旅が始まる。</p>',
                    2: '<figure><img src="picture.png" alt="Earlier illustration"/></figure>',
                    3: '<p>川沿いを歩いた。</p>',
                    4: '<figure><img src="wide.png" alt="Later illustration"/></figure>',
                    5: '<p>夕方に家へ帰った。</p>',
                }[chapter]
                write(archive, f"OPS/chapter{chapter}.xhtml",
                      f'<html {NS}><head><title>Part {chapter}</title></head><body>{body}</body></html>')
                continue
            body = [f"<h1>第{chapter}章 文字組み</h1>",
                    '<figure><img src="picture.png" alt="青と黄色の見本"/></figure>',
                    '<p><ruby>青空<rp>（</rp><rt>あおぞら</rt><rp>）</rp></ruby>を見上げた。</p>']
            if filename == "Reader-Review.epub":
                body[1] = ('<svg xmlns="http://www.w3.org/2000/svg" '
                           'xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 112 64">'
                           '<title>青と黄色の見本</title><image xlink:href="picture.png"/>'
                           '<image href="https://example.invalid/remote.svg"/>'
                           '<script>document.documentElement.dataset.evil = "yes";</script>'
                           '<foreignObject><img src="picture.png"/></foreignObject></svg>')
            if chapter == 1:
                body += [
                    '<script>document.documentElement.dataset.evil = "yes";</script>',
                    '<img src="https://example.invalid/remote.png" alt="remote"/>',
                    '<p onclick="document.documentElement.dataset.evil = &quot;yes&quot;">安全な本文。</p>',
                    '<style>@import url("https://example.invalid/reader.css");</style>',
                ]
            for idx in range(1, paragraphs + 1):
                body.append(f'<p id="section-{idx}">段落{chapter}の{idx}。小さな庭に青い光が差し、丸い石の上を影がゆっくり動く。'
                            "次の行では風が止まり、紙の端が静かに戻る。言葉の間合いを一つずつ確かめる。</p>")
            write(archive, f"OPS/chapter{chapter}.xhtml",
                  f'<html {NS} lang="ja"><head><title>章</title></head><body>{"".join(body)}</body></html>')


book("Japanese-Small.epub", 3, 28)
book("Reader-Review.epub", 2, 60)
book("Japanese-Large.epub", 64, 96)
book("Protected.epub", 1, 1, encryption=DRM)
book("Obfuscated-Font.epub", 1, 1, encryption=FONT)
book("Unsafe-Path.epub", 1, 1, unsafe_path="../test.txt")
(ROOT / "Invalid.epub").write_bytes(b"This is intentionally not a ZIP archive.\n")
cases = [
    {"parts": ["  青", "空\n", "  かな\t"], "normalized": "青空 かな", "count": 5},
    {"parts": ["か", "\u3099", "  ", "👩‍👩‍👧‍👦", "　", "𠮷"], "normalized": "が 👩‍👩‍👧‍👦　𠮷", "count": 5},
    {"parts": ["\f\r\n\t "], "normalized": "", "count": 0},
    {"parts": ["雪", "\u00a0", "月"], "normalized": "雪 月", "count": 3},
]
cases.extend([
    {"parts": [" 私は ", "空", " と", "AI👩‍👩‍👧‍👦", "。 "], "normalized": "私は 空 とAI👩‍👩‍👧‍👦。", "count": 10,
     "markup": '<p data-block="0"> 私は <ruby>空<rp>(</rp><rt>そら</rt><rp>)</rp></ruby> と<br>AI👩‍👩‍👧‍👦。 </p>'},
    {"parts": ["「Mix 42」 ", "猫", "、", "次。」"], "normalized": "「Mix 42」 猫、次。」", "count": 14,
     "markup": '<p data-block="0">「Mix 42」 <ruby>猫<rt>ねこ</rt></ruby>、次。」</p>'},
])
(ROOT / "PositionText.json").write_text(json.dumps(cases, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

def m2_book():
    import io
    import random

    name = "M2-Illustrated.epub"
    book(name, 64, 96)
    base = io.BytesIO((ROOT / name).read_bytes())
    def picture(seed):
        rng = random.Random(seed)
        width, height = 600, 600
        pixels = b"".join(b"\0" + rng.randbytes(width * 3) for _ in range(height))
        def chunk(name, data):
            return struct.pack(">I", len(data)) + name + data + struct.pack(">I", zlib.crc32(name + data))
        return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">2I5B", width, height, 8, 2, 0, 0, 0))
                + chunk(b"IDAT", zlib.compress(pixels)) + chunk(b"IEND", b""))
    with zipfile.ZipFile(base) as source, zipfile.ZipFile(ROOT / name, "w") as output:
        for entry in source.infolist():
            data = source.read(entry)
            if entry.filename == "OPS/book.opf":
                data = data.replace(b"</manifest>",
                    b'<item id="css" href="style.css" media-type="text/css"/>'
                    b'<item id="cover" href="cover.png" media-type="image/png" properties="cover-image"/>'
                    b'<item id="last" href="last.png" media-type="image/png"/></manifest>')
            elif entry.filename == "OPS/chapter1.xhtml":
                data = data.replace(b"</head>", b'<link rel="stylesheet" href="style.css"/></head>')
                data = data.replace(b"</body>", (
                    '<p><span class="marked">強調</span> <span style="text-orientation: sideways">2026</span>'
                    ' <span class="combined">12</span> <img class="gaiji" src="picture.png" alt="字"/> 探索語</p>'
                    '<p><span style="text-emphasis: url(https://example.invalid/)">安全</span></p></body>'
                ).encode("utf-8"))
            elif entry.filename == "OPS/chapter64.xhtml":
                data = data.replace(b'picture.png', b'last.png')
            write(output, entry.filename, data, entry.compress_type != zipfile.ZIP_STORED)
        write(output, "OPS/style.css", '.marked { text-emphasis: filled dot; background: url(https://example.invalid/x); }'
              'span.combined { text-combine-upright: all; }')
        write(output, "OPS/cover.png", picture(1))
        write(output, "OPS/last.png", picture(2))


m2_book()
book("M3-SplitChapter.epub", chapters=5, paragraphs=0, split_chapter=True)
