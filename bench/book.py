"""Set one existing LaTeX book with and without totalfit and count the faults.

python bench/book.py path/to/main.tex            (LuaLaTeX must be on the path)

Copies of the main file, main-plain.tex and main-totalfit.tex, are written next
to it. The book itself is not changed. The counts follow
TESTS.md, but the script does not know whether the bottom of the pages is ragged.
With a ragged bottom every short page is uneven.
"""
import argparse
import csv
import re
import subprocess
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from run import METHODS, MOST_RUNS, environment, is_miktex


def prepare(main, method):
    text = main.read_text(encoding="utf-8", errors="surrogateescape")
    start = re.search(r"^[^%\n]*\\begin\{document\}", text, re.M).start()
    extra = "\n\\usepackage{pagemeasure}\n" + METHODS[method] + "\n"
    copy = main.with_name(f"{main.stem}-{method}.tex")
    copy.write_text("\\RequirePackage{luatex85}\n" + text[:start] + extra + text[start:],
                    encoding="utf-8", errors="surrogateescape", newline="\n")
    return copy


def compile_book(tex, method, flags):
    """Run LuaLaTeX until nothing changes. Returns (runs, settled)."""
    for run in range(1, (MOST_RUNS if method == "totalfit" else 4) + 1):
        subprocess.run(["lualatex", *flags, "-interaction=nonstopmode", tex.name], cwd=tex.parent,
                       env=environment(None), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        log = tex.with_suffix(".log").read_text(encoding="utf-8", errors="replace")
        if "no output PDF file produced" in log:
            raise SystemExit(f"{tex.name} does not compile; see its log file")
        if run == 1 and tex.with_suffix(".idx").exists():
            subprocess.run(["makeindex", "-q", tex.with_suffix(".idx").name], cwd=tex.parent)
        again = any(s in log for s in ("Rerun to get", "Label(s) may have changed", "rerunfilecheck Warning"))
        if run > 1 and not again and (method != "totalfit" or "plan is stable" in log):
            return run, True
    return run, False


def count(tex):
    with open(tex.with_suffix(".csv")) as f:
        pages = [{k: float(v) for k, v in row.items()} for row in csv.DictReader(f)]
    rows = [r for r in pages if r["lines"]]
    line = 0.9 * Counter(r["baseline"] for r in rows).most_common(1)[0][0]
    short = [r for r in rows if not r["authorend"] and r["short"] > line]
    return {"pages": len(pages), "widows": sum(r["widow"] for r in rows),
            "orphans": sum(r["orphan"] for r in rows), "short": len(short),
            "uneven": sum(r["short"] > r["stretch"] + 0.01 for r in short),
            "very loose lines": sum(r["loose"] for r in rows)}


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("main", type=Path)
    main_file = ap.parse_args().main.resolve()
    flags = ["-disable-installer"] if is_miktex() else []
    methods = ("plain", "totalfit")

    def one(method):
        tex = prepare(main_file, method)
        runs, settled = compile_book(tex, method, flags)
        return count(tex) | {"runs": runs, "settled": "yes" if settled else "NO"}

    with ThreadPoolExecutor(len(methods)) as pool:
        results = dict(zip(methods, pool.map(one, methods)))
    print(f"{'':<18}{'LaTeX':>9}{'totalfit':>10}")
    for key, plain in results["plain"].items():
        cells = [v if isinstance(v, str) else f"{v:.0f}" for v in (plain, results["totalfit"][key])]
        print(f"{key:<18}{cells[0]:>9}{cells[1]:>10}")


if __name__ == "__main__":
    main()
