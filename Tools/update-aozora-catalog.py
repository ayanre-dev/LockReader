"""Build the bundled catalog from Aozora Bunko's extended UTF-8 catalog ZIP.

Source: https://www.aozora.gr.jp/index_pages/list_person_all_extended_utf8.zip
"""

import argparse
import csv
import io
import json
import re
import zipfile
from collections import defaultdict
from pathlib import Path
from urllib.parse import urlsplit


def select_works(rows):
    grouped = defaultdict(list)
    for row in rows:
        grouped[row["作品ID"]].append(row)

    editions = {}
    for work_id, contributors in sorted(grouped.items(), key=lambda item: int(item[0])):
        if len(contributors) != 1:
            continue
        entry = contributors[0]
        death = entry["没年月日"]
        if (
            entry["役割フラグ"] != "著者"
            or entry["作品著作権フラグ"] != "なし"
            or entry["人物著作権フラグ"] != "なし"
            or not re.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}", death)
            or death > "1955-12-31"
            or entry["文字遣い種別"] != "新字新仮名"
            or not {"913", "K913"}.intersection(entry["分類番号"].split())
            or entry["XHTML/HTMLファイル符号化方式"] != "ShiftJIS"
        ):
            continue

        url = urlsplit(entry["XHTML/HTMLファイルURL"])
        path = url.path.removeprefix("/")
        if (
            url.scheme not in {"https", "http"}
            or url.netloc != "www.aozora.gr.jp"
            or url.query
            or url.fragment
            or not re.fullmatch(rf"cards/[0-9]{{6}}/files/{int(work_id)}_[0-9]+\.html", path)
        ):
            continue

        title = entry["作品名"].strip()
        author = f'{entry["姓"].strip()}{entry["名"].strip()}'
        # Outside Shift_JIS, Aozora headings can substitute a gaiji note for a title character.
        # Those editions cannot pass the reader's exact title check.
        try:
            if title.encode("shift_jis").decode("shift_jis") != title:
                continue
        except UnicodeError:
            continue
        if title and author:
            editions.setdefault((title, author), {"title": title, "author": author, "path": path})
    return list(editions.values())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("index", type=Path, help="Official extended UTF-8 ZIP")
    parser.add_argument("output", type=Path, help="Destination JSON file")
    args = parser.parse_args()
    with zipfile.ZipFile(args.index) as archive:
        with archive.open("list_person_all_extended_utf8.csv") as source:
            works = select_works(csv.DictReader(io.TextIOWrapper(source, encoding="utf-8-sig", newline="")))
    if len(works) < 1000 or not {"走れメロス", "こころ", "坊っちゃん", "銀河鉄道の夜"} <= {
        work["title"] for work in works
    }:
        raise SystemExit("The index did not yield the expected public-domain catalog.")
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with args.output.open("w", encoding="utf-8", newline="\n") as destination:
        destination.write("[\n")
        destination.write(",\n".join(json.dumps(work, ensure_ascii=False) for work in works))
        destination.write("\n]\n")
    print(f"Catalog contains {len(works)} works by {len({work['author'] for work in works})} authors.")


if __name__ == "__main__":
    main()
