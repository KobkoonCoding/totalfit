"""Fetch the test texts and turn them into LaTeX files.

python bench/texts.py [--cache DIR]

Writes bench/texts/*.tex. Sources: five books of Project Gutenberg (public
domain in the USA) and three chapters of the Stacks project (GNU FDL 1.2+).
The texts are not part of this repository. A checksum that differs only means
that the source has been updated since the published results were made.
"""
import argparse
import hashlib
import io
import re
import shutil
import urllib.request
import zipfile
from pathlib import Path

from gut2tex import convert
from makebook import make_book

HERE = Path(__file__).resolve().parent
OUT = HERE / "texts"
PG = "https://www.gutenberg.org/cache/epub/{0}/pg{0}.txt"
STACKS = "https://raw.githubusercontent.com/stacks/stacks-project/c304430680067bbf297f5de395d173e0d2e42e3a/{}.tex"
SOURCES = {
    "pg84.txt": (PG.format(84), "2b97b7f8"), "pg1661.txt": (PG.format(1661), "922e2a12"),
    "pg1228.txt": (PG.format(1228), "362142cb"), "pg35.txt": (PG.format(35), "2892e919"),
    "g38769.zip": ("https://www.gutenberg.org/files/38769/38769-t.zip", "90a5fd47"),
    "preamble.tex": (STACKS.format("preamble"), "3191aa40"),
    "topology.tex": (STACKS.format("topology"), "c6bac8dc"),
    "categories.tex": (STACKS.format("categories"), "cae86301"),
    "schemes.tex": (STACKS.format("schemes"), "08475a01"),
}


def fetch(name, cache):
    url, start = SOURCES[name]
    path = cache / name
    if not path.exists():
        print("fetching", url)
        request = urllib.request.Request(url, headers={"User-Agent": "totalfit-bench"})
        with urllib.request.urlopen(request, timeout=120) as answer:
            path.write_bytes(answer.read())
    data = path.read_bytes()
    if not hashlib.sha256(data).hexdigest().startswith(start):
        print(f"note: {name} differs from the version used for the published results")
    return data


def text(name, cache):
    return fetch(name, cache).decode("utf-8-sig").replace("\r\n", "\n")


def write(name, body):
    (OUT / name).write_text(body, encoding="utf-8", newline="\n")
    print("wrote", name)


def hardy(cache):
    """Chapters I to III of Hardy's book, with the few changes LuaLaTeX needs."""
    with zipfile.ZipFile(io.BytesIO(fetch("g38769.zip", cache))) as z:
        source = z.read("38769-t/38769-t.tex").decode("utf-8").replace("\r\n", "\n")
        for item in z.namelist():
            if "/images/" in item and not item.endswith("/"):
                target = OUT / "images" / Path(item).name
                target.parent.mkdir(exist_ok=True)
                target.write_bytes(z.read(item))
    source = source[: source.index("\\Chapter{IV}{LIMITS")]
    changes = [
        ("\\usepackage[symbol,perpage]{footmisc}", "\\usepackage{footmisc}"),
        ("\\usepackage{icomma}", "%\\usepackage{icomma}"),
        ("\\usepackage[pdftex,\n", "\\usepackage[\n"),
        ("\\DeclareUnicodeCharacter{00A3}",
         "\\providecommand\\DeclareUnicodeCharacter[2]{\\AddToHook{begindocument/end}{%\n"
         "  \\begingroup\\lccode`\\~=\"#1 \\lowercase{\\endgroup\\protected\\gdef~}{#2}\\catcode\"#1=13 }}\n"
         "\\DeclareUnicodeCharacter{00A3}"),
    ]
    for old, new in changes:
        assert old in source, old
        source = source.replace(old, new, 1)
    return source + "\\end{document}\n"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--cache", type=Path, default=HERE / "downloads")
    cache = ap.parse_args().cache
    cache.mkdir(parents=True, exist_ok=True)
    OUT.mkdir(exist_ok=True)
    chapter = r"^([IVX]+\. [A-Z][A-Z ,.’-]+)$"
    holmes = convert(text("pg1661.txt", cache), r"^I\. A SCANDAL", chapter)
    origin = convert(text("pg1228.txt", cache), r"^INTRODUCTION\.?\s*$(?=\s+When on board)",
                     r"^(CHAPTER [IVX]+\..*|INTRODUCTION\.?)$")
    time = convert(text("pg35.txt", cache), r"^\s*I\.?\s*$", r"^\s*[IVX]+\.?\s*$")
    write("frank.tex", convert(text("pg84.txt", cache), r"^Letter 1\s*$(?=[\s\S]{0,40}\n\n)",
                               r"^(Letter|Chapter) \d+\b.*"))
    write("holmes.tex", convert(text("pg1661.txt", cache), r"^I\. A SCANDAL", chapter, 700))
    write("origin.tex", convert(text("pg1228.txt", cache), r"^INTRODUCTION\.?\s*$(?=\s+When on board)",
                                r"^(CHAPTER [IVX]+\..*|INTRODUCTION\.?)$", 400))
    write("koma.tex", make_book(origin, skip=420, take=300, fig=12, note=5, chapter=45))
    write("time.tex", make_book(time, take=500, fig=14, note=8, width=7))
    write("two.tex", make_book(holmes, skip=760, take=400, fig=9, note=6, width=6)
          .replace("\\chapter{", "\\section{"))
    for name in ("topology", "categories", "schemes"):
        body = text(name + ".tex", cache)
        write(name + ".tex", "".join(l for l in body.splitlines(True)
                                     if "input{chapters}" not in l and "\\bibliography" not in l))
    write("preamble.tex", text("preamble.tex", cache))
    write("hardy.tex", hardy(cache))


if __name__ == "__main__":
    main()
