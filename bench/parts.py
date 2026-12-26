"""Books with multicols and longtable: only these parts are left to LaTeX.

python bench/parts.py [--out DIR] [--books a,b]     (needs no other files)

The texts are random words, the same on every computer. For each book:
- it settles within five runs, and the text is the same as without the package;
- the expected number of parts is left to LaTeX, and paragraphs elsewhere are
  still changed (or not, where every chapter has such a part);
- after a paragraph is added behind a table, the plan of the other chapters
  still holds: the next run is stable and no planned change is refused.
"""
import argparse
import random
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from run import HERE, environment, is_miktex

WORDS = """the of and to in a is that it was for on are as with his they at be this from have or by
one had not but what all were when we there can an your which their said if do will each about how up
out them then she many some so these would other into has more her two like him see time could no make
than first been its who now people my made over did down only way find use may water long little very
after words called just where most know""".split()
HEAD = r"""\documentclass[11pt]{book}
\usepackage[a5paper,margin=18mm]{geometry}
\usepackage{microtype,longtable,multicol}
"""
MOST_RUNS, CHAPTERS, PARAGRAPHS = 5, 6, 28
# name: (chapters with a table, chapters with columns, environment of the index, parts)
BOOKS = {"unused": ((), (), None, 0), "theindex": ((), (), "theindex", 0), "table": ((2,), (), None, 1), "index": ((), (), "multicols", 1),
         "both": ((0, 3), (), "multicols", 3), "tables": (range(6), (), None, 6), "columns": ((), range(6), None, 6)}


def words(r, n):
    return (" ".join(r.choice(WORDS) for _ in range(n)) + ".").capitalize()


def book(name, extra=False):
    tables, columns, index, _ = BOOKS[name]
    r = random.Random(11)
    out = []
    for c in range(CHAPTERS):
        out.append(rf"\chapter{{Part {'ABCDEF'[c]}}}")
        for i in range(PARAGRAPHS):
            out.append(words(r, r.randint(25, 140)))
            if i == 12 and c in tables:
                rows = "\n".join(f"{words(r, 3)} & {words(r, 4)}\\\\" for _ in range(70))
                out.append(f"\\begin{{longtable}}{{ll}}\n{rows}\n\\end{{longtable}}")
                if extra:
                    out.append("This paragraph came later. " * 5)
            if i == 12 and c in columns:
                text = "\n\n".join(words(r, 90) for _ in range(8))
                out.append(f"\\begin{{multicols}}{{2}}\n{text}\n\\end{{multicols}}")
    entries = [f"{r.choice(WORDS)}, {r.randint(1, 40)}" for _ in range(160)]
    if index == "theindex":
        text = "\n".join(f"\\item {e}" for e in entries)
        out.append(f"\\begin{{theindex}}\n{text}\n\\end{{theindex}}")
    elif index:
        text = "\n\n".join(entries)
        out.append(f"\\chapter*{{Index}}\\begin{{multicols}}{{2}}\n{text}\n\\end{{multicols}}")
    return "\n\n".join(out)


def compile_book(job, text, package, runs):
    Path(OUT / f"{job}.tex").write_text(
        f"{HEAD}{package}\n\\begin{{document}}\n{text}\n\\end{{document}}\n", encoding="utf-8", newline="\n")
    for n in range(1, runs + 1):
        subprocess.run(["lualatex", *FLAGS, "-interaction=nonstopmode", f"{job}.tex"], cwd=OUT, env=ENV,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=300)
        log = (OUT / f"{job}.log").read_text(encoding="utf-8", errors="replace")
        if "plan is stable" in log:
            break
    return n, log


def same_text(a, b):
    done = subprocess.run([sys.executable, HERE / "check_text.py", OUT / f"{a}.pdf", OUT / f"{b}.pdf"],
                          stdout=subprocess.DEVNULL)
    return done.returncode == 0


def number(pattern, log):
    found = re.search(pattern, log)
    return int(found.group(1)) if found else 0


def check(name):
    parts, package = BOOKS[name][3], r"\usepackage{totalfit}"
    for old in OUT.glob(f"{name}-*.*"):
        old.unlink()
    compile_book(f"{name}-plain", book(name), "", 1)
    n, log = compile_book(f"{name}-fit", book(name), package, MOST_RUNS)
    changed = number(r"changed=(\d+)", log)
    good = ("plan is stable" in log and same_text(f"{name}-plain", f"{name}-fit")
            and number(r"(\d+) part\(s\)", log) == parts and (changed > 0) == (parts < CHAPTERS))
    note = f"{n} runs, {parts} parts left to LaTeX, {changed} paragraphs changed"
    if name == "table":
        compile_book(f"{name}-more", book(name, True), "", 1)
        _, log = compile_book(f"{name}-fit", book(name, True), package, 1)
        refused = number(r"refused=(\d+)", log)
        good = good and "plan is stable" in log and refused == 0 and same_text(f"{name}-more", f"{name}-fit")
        note += f"; after an edit {refused} changes refused"
    return f"{name:8} {'ok    ' if good else 'FAILED'} {note}", good


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", type=Path, default=HERE / "out" / "parts")
    ap.add_argument("--books", default=",".join(BOOKS))
    a = ap.parse_args()
    OUT = a.out.resolve()
    OUT.mkdir(parents=True, exist_ok=True)
    ENV, FLAGS = environment(None), ["-disable-installer"] if is_miktex() else []
    with ThreadPoolExecutor(3) as pool:
        results = list(pool.map(check, a.books.split(",")))
    print("\n".join(line for line, _ in results))
    sys.exit(not all(good for _, good in results))
