"""Compare page-breaking methods on the test texts.

python bench/texts.py                     fetch and convert the texts (once)
python bench/run.py [--out DIR] [--docs a,b] [--methods a,b] [--jobs N]
                    [--texmf DIR]         folder with lua-widow-control, if the
                                          TeX distribution does not have it

Each document is set with every method. The pages are measured by
pagemeasure.lua, which does not know the method. In documents with two columns
every column is measured like a page. For totalfit two more things
are checked: every page has the height that the plan predicted, and the text is
the same as without the package (needs PyMuPDF).
"""
import argparse
import csv
import os
import re
import shutil
import statistics
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
TEXTS = HERE / "texts"
MOST_RUNS = 13

ONE = (r"\documentclass[11pt]{article}\usepackage[paperwidth=6in,paperheight=9in,"
       r"margin=0.9in,heightrounded]{geometry}")
BOOK = (r"\documentclass[10pt,twoside]{book}\usepackage[paperwidth=5.5in,paperheight=8.5in,"
        r"margin=0.8in,heightrounded]{geometry}")
TWO = r"\documentclass[10pt,twocolumn]{article}\usepackage[a4paper,margin=0.8in,heightrounded]{geometry}"
KOMA = (r"\documentclass[11pt,twoside,headings=normal]{scrbook}\usepackage[paperwidth=6in,"
        r"paperheight=9in,margin=0.9in,heightrounded]{geometry}\usepackage{hyperref}")
FLUSH, LINKS = r"\flushbottom", r"\usepackage{hyperref}"

# name: (text, preamble) or (text, None) for a complete LaTeX file
DOCS = {f"{t}-{k}": (t, p) for t in ("frank", "holmes", "origin")
        for k, p in (("r", ONE), ("f", BOOK + FLUSH), ("t", TWO))}
DOCS |= {"topology": ("topology", None), "categories": ("categories", None)}
FIRST = list(DOCS)
DOCS |= {"hardy": ("hardy", None), "schemes": ("schemes", None), "koma": ("koma", KOMA),
         "time": ("time", BOOK + LINKS), "two": ("two", TWO + LINKS)}
SECOND = [d for d in DOCS if d not in FIRST]

METHODS = {
    "plain": "",
    "nowidow": r"\widowpenalty=10000 \clubpenalty=10000 ",
    "lwc": r"\usepackage{lua-widow-control}",
    "lwc-balanced": r"\usepackage[balanced]{lua-widow-control}",
    "lwc-strict": r"\usepackage[strict]{lua-widow-control}",
    "totalfit": r"\usepackage{totalfit}",
}


def source(doc, method):
    text, preamble = DOCS[doc]
    extra = "\n".join([r"\usepackage[final,activate={true,nocompatibility}]{microtype}",
                       r"\usepackage{pagemeasure}", METHODS[method]])
    if preamble is None:
        whole = (TEXTS / f"{text}.tex").read_text(encoding="utf-8")
        head, body = whole.split("\n\\begin{document}", 1)
        return "\\RequirePackage{luatex85}\n" + head + "\n" + extra + "\n\\begin{document}" + body
    toc = "\\tableofcontents\n" if doc == "koma" else ""
    path = (TEXTS / f"{text}.tex").as_posix()
    return f"{preamble}\n{extra}\n\\begin{{document}}\n{toc}\\input{{{path}}}\n\\end{{document}}\n"


def environment(texmf):
    here = [HERE.parent, HERE, TEXTS] + ([Path(texmf)] if texmf else [])
    paths = os.pathsep.join([p.as_posix() for p in here[:3]] + [p.as_posix() + "//" for p in here[3:]])
    paths = "." + os.pathsep + paths + os.pathsep
    return dict(os.environ, TEXINPUTS=paths, LUAINPUTS=paths)


def is_miktex():
    out = subprocess.run(["lualatex", "--version"], capture_output=True, text=True).stdout
    return "MiKTeX" in out


def compile_one(doc, method, out, env, flags):
    """Compile until nothing changes. Returns the number and the times of the runs."""
    job = f"{doc}-{method}"
    for old in out.glob(job + ".*"):
        old.unlink()
    (out / f"{job}.tex").write_text(source(doc, method), encoding="utf-8", newline="\n")
    seconds = []
    for _ in range(MOST_RUNS if method == "totalfit" else 3):
        start = time.perf_counter()
        subprocess.run(["lualatex", *flags, "-interaction=nonstopmode", job + ".tex"], cwd=out, env=env,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=900)
        seconds.append(time.perf_counter() - start)
        log = (out / f"{job}.log").read_text(encoding="utf-8", errors="replace")
        if "no output PDF file produced" in log and len(seconds) < 4:
            # several LuaLaTeX processes can clash over the font cache at start
            print("compiling again:", job, flush=True)
            continue
        again = "Rerun to get" in log or "Label(s) may have changed" in log or "rerunfilecheck Warning" in log
        if method == "totalfit" and "plan is stable" in log and not again:
            break
        if method != "totalfit" and not again and len(seconds) > (DOCS[doc][1] is None or doc == "koma"):
            break
    return seconds


def pages(out, doc, method):
    with open(out / f"{doc}-{method}.csv") as f:
        return [{k: float(v) for k, v in row.items()} for row in csv.DictReader(f)]


def is_ragged(doc):
    return doc.endswith("-r")


def is_two_column(doc):
    return doc.endswith("-t") or doc == "two"


def measure(out, doc, method):
    # a row is a page, or a column of a document with two columns
    rows = [r for r in pages(out, doc, method) if r["lines"]]
    line = 0.9 * rows[0]["baseline"]
    short = [r for r in rows if not r["authorend"] and r["short"] > line]
    # a flush page is uneven when it cannot even be stretched to full height
    uneven = [r for r in short if is_ragged(doc) or r["short"] > r["stretch"] + 0.01]
    total = lambda k: sum(r[k] for r in rows)
    count = (len(rows) + 1) // 2 if is_two_column(doc) else len(rows)
    return dict(pages=count, widows=total("widow"), orphans=total("orphan"), short=len(short),
                uneven=len(uneven), loose=total("loose"), badness=total("badsum"), lines=total("lines"))


def check_prediction(out, doc):
    """Compare each page with the plan: (exact, compared, left to LaTeX, largest error in pt).

    A plan line has the end, a fingerprint, the expected free space, the height
    and the beginning of a page. Where a part of the document was left to LaTeX
    the lines are not contiguous; such parts are found from both ends."""
    lines = [l.split() for l in (out / f"{doc}-totalfit.tfp").read_text().splitlines() if l.startswith("B ")]
    rows = pages(out, doc, "totalfit")
    runs, last = [], None
    for l in lines:
        if l[6:8] != last:
            runs.append([])
        runs[-1].append(float(l[4]))
        last = l[1:3]
    planned = {}
    if runs and lines[0][6:8] == ["0", "0"]:
        planned.update(enumerate(runs[0]))
    if len(runs) > 1:
        planned.update({len(rows) - len(runs[-1]) + k: v for k, v in enumerate(runs[-1])})
    # the free space of the last page and of pages ended by the author is not
    # decided by the plan
    use = [i for i, r in enumerate(rows[:-1]) if r["lines"] and not r["authorend"] and i in planned]
    errors = [abs(planned[i] - rows[i]["short"]) for i in use]
    return sum(e <= 0.01 for e in errors), len(use), max(0, len(rows) - len(lines)), max(errors, default=0)


def table(title, docs, methods, results, file):
    head = ("method", "pages", "widows", "orphans", "short", "uneven", "v.loose", "badness")
    print(f"\n{title}", file=file)
    print("".join(h.rjust(14 if i == 0 else 9) for i, h in enumerate(head)), file=file)
    head = [h.replace("v.", "") for h in head]
    for m in methods:
        t = {}
        for d in docs:
            for k, v in results[d, m].items():
                t[k] = t.get(k, 0) + v
        cells = [m] + [f"{t[k]:.0f}" for k in head[1:-1]] + [f"{t['badness'] / t['lines']:.2f}"]
        print("".join(c.rjust(14 if i == 0 else 9) for i, c in enumerate(cells)), file=file)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--out", type=Path, default=HERE / "out")
    ap.add_argument("--docs", default=",".join(DOCS))
    ap.add_argument("--methods", default=",".join(METHODS))
    ap.add_argument("--jobs", type=int, default=max(1, (os.cpu_count() or 2) // 2))
    ap.add_argument("--texmf")
    a = ap.parse_args()
    out = a.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    if (TEXTS / "images").exists():
        shutil.copytree(TEXTS / "images", out / "images", dirs_exist_ok=True)
    docs, methods = a.docs.split(","), a.methods.split(",")
    env, flags = environment(a.texmf), ["-disable-installer"] if is_miktex() else []
    with ThreadPoolExecutor(a.jobs) as pool:
        tasks = {(d, m): pool.submit(compile_one, d, m, out, env, flags) for d in docs for m in methods}
    runs = {k: t.result() for k, t in tasks.items()}
    results = {(d, m): measure(out, d, m) for d in docs for m in methods}

    ok = True
    with open(out / "report.txt", "w", encoding="utf-8") as file:
        for title, group in (("First test", FIRST), ("Second test", SECOND)):
            group = [d for d in group if d in docs]
            if group:
                table(f"{title}: {', '.join(group)}", group, methods, results, file)
        for d in docs:
            table(d, [d], methods, results, file)
        if "totalfit" in methods:
            print("\ndocument     runs plain  settled  as predicted  largest error  left to LaTeX  time ratio  text", file=file)
            for d in docs:
                log = (out / f"{d}-totalfit.log").read_text(encoding="utf-8", errors="replace")
                settled = "plan is stable" in log
                exact, n, left, error = check_prediction(out, d)
                ratio = statistics.median(runs[d, "totalfit"]) / statistics.median(runs[d, "plain"]) if "plain" in methods else 0
                text = "-"
                if "plain" in methods:
                    r = subprocess.run([sys.executable, HERE / "check_text.py", out / f"{d}-plain.pdf",
                                        out / f"{d}-totalfit.pdf"], capture_output=True, text=True, encoding="utf-8")
                    text = "same" if r.returncode == 0 else (r.stdout + r.stderr).strip().splitlines()[0]
                ok &= settled and exact == n and text in ("same", "-")
                plain = len(runs[d, "plain"]) if "plain" in methods else 0
                print(f"{d:<11}{len(runs[d, 'totalfit']):>6}{plain:>6}{'yes' if settled else 'NO':>9}{exact:>10}/{n:<4}"
                      f"{error:>12.2f}pt{left:>12}{ratio:>14.1f}  {text}", file=file)
    print((out / "report.txt").read_text(encoding="utf-8"))
    sys.exit(not ok)


if __name__ == "__main__":
    main()
