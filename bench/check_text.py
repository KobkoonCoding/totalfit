"""Check that a page-breaking method loses, adds and moves no text.

python check_text.py REFERENCE.pdf OTHER.pdf...     (needs PyMuPDF)

1. Every character occurs equally often in both files. Spaces, hyphens and
   digits are ignored, because line ends, page numbers and page references may
   change; running heads are left out.
2. The running text (main font size) is the same sequence of characters.
   Captions are left out here, because figures may move.
3. No running text sits more than 3pt lower on a page than the lowest one of the
   reference (indices in a last line may), so nothing runs off the page.
"""
import re
import sys
from collections import Counter

import fitz

DROP = set(" \t\n\u00a0\u00ad-\u2010\u2011") | set("0123456789")


def clean(t):
    return "".join(c for c in t if c not in DROP)


def read(path):
    """Pieces of text as (text, size, baseline, is_caption), without running heads."""
    pages = []
    for page in fitz.open(path):
        lines = [l for b in page.get_text("dict")["blocks"] for l in b.get("lines", [])]
        pages.append(lines)
    # Running heads are found by comparing pages: on many pages the first line is
    # at one and the same height, and the text below starts at another height that
    # is the same on many pages too and more than a line away.
    first, second = Counter(), Counter()
    for lines in pages:
        ys = sorted({round(l["spans"][0]["origin"][1], 1) for l in lines})
        size = Counter(round(s["size"], 1) for l in lines for s in l["spans"]).most_common(1)
        if len(ys) > 5 and ys[1] - ys[0] > 1.55 * size[0][0]:
            first[ys[0]] += 1
            second[ys[1]] += 1
    at = None
    if first and first.most_common(1)[0][1] > 0.25 * len(pages) and second.most_common(1)[0][1] > 0.2 * len(pages):
        at = first.most_common(1)[0][0]
    out = []
    for lines in pages:
        for l in lines:
            whole = clean("".join(s["text"] for s in l["spans"]))
            y = l["spans"][0]["origin"][1]
            if at is not None and abs(y - at) < 1:
                continue
            caption = re.match(r"(Figure|Fig\.|Table)\W*", whole) is not None
            out += [(clean(s["text"]), s["size"], s["origin"][1], caption) for s in l["spans"]]
    return out


def compare(a, b):
    A, B = read(a), read(b)
    ca, cb = (Counter("".join(x[0] for x in d)) for d in (A, B))
    lost, extra = ca - cb, cb - ca
    sizes = Counter()
    for t, size, *_ in A:
        sizes[round(size, 1)] += len(t)
    main = sizes.most_common(1)[0][0]
    body = [[x for x in d if abs(x[1] - main) < 0.4] for d in (A, B)]      # microtype scales a little
    ta, tb = ("".join(x[0] for x in d if not x[3]) for d in body)
    same = ta == tb
    inside = max(x[2] for x in body[1]) <= max(x[2] for x in body[0]) + 3
    name = re.sub(r".*[/\\]", "", str(b))
    print(f"{name}: {sum(ca.values())} characters, lost {sum(lost.values())}, "
          f"extra {sum(extra.values())}; running text of {len(ta)} characters "
          f"{'identical' if same else 'DIFFERENT'}{'' if inside else ', TEXT BELOW THE PAGE'}")
    if lost or extra:
        print("   lost", dict(lost.most_common(8)), "extra", dict(extra.most_common(8)))
    if not same:
        i = next((k for k, (x, y) in enumerate(zip(ta, tb)) if x != y), min(len(ta), len(tb)))
        print("   first difference:", ascii(ta[max(0, i - 40):i + 30]), "|", ascii(tb[max(0, i - 40):i + 30]))
    return not lost and not extra and same and inside


if __name__ == "__main__":
    results = [compare(sys.argv[1], other) for other in sys.argv[2:]]
    sys.exit(not all(results))
