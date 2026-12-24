"""Draw the two figures of the README from the output of run.py.

python bench/figures.py OUTDIR DOCSDIR       (needs matplotlib and PyMuPDF)
"""
import csv
import sys
from pathlib import Path

import fitz
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

from run import DOCS, METHODS, measure

out, docs = Path(sys.argv[1]), Path(sys.argv[2])
NAMES = {"plain": "LaTeX defaults", "nowidow": "penalties at 10000", "lwc": "lua-widow-control, default",
         "lwc-balanced": "lua-widow-control, balanced", "lwc-strict": "lua-widow-control, strict",
         "totalfit": "totalfit"}
INK, SOFT, GRAY, BLUE, ORANGE = "#191919", "#666666", "#b9b9b6", "#257de0", "#f47230"
plt.rcParams.update({"font.family": "sans-serif", "font.size": 9, "text.color": INK})


def totals():
    result = {}
    for m in METHODS:
        t = {}
        for d in DOCS:
            for k, v in measure(out, d, m).items():
                t[k] = t.get(k, 0) + v
        result[m] = (t["widows"] + t["orphans"], t["uneven"], t["loose"])
    return result


def chart():
    data = totals()
    count = sum(measure(out, d, "plain")["pages"] for d in DOCS)
    fig, axes = plt.subplots(1, 3, figsize=(9.2, 2.7), sharey=True)
    titles = ["Widows and orphans", "Uneven pages", "Very loose lines"]
    order = list(METHODS)[::-1]
    for k, (ax, title) in enumerate(zip(axes, titles)):
        values = [data[m][k] for m in order]
        ax.barh([NAMES[m] for m in order], values, height=0.55,
                color=[BLUE if m == "totalfit" else GRAY for m in order])
        for y, v in enumerate(values):
            ax.text(v + max(values) * 0.02, y, f"{v:,.0f}", va="center", color=INK)
        ax.set_title(title, loc="left", fontsize=10, color=INK)
        ax.set_xlim(0, max(values) * 1.18)
        ax.set_xticks([])
        ax.tick_params(length=0, colors=SOFT)
        for side in ax.spines.values():
            side.set_visible(False)
        ax.spines["left"].set_visible(True)
        ax.spines["left"].set_color("#d8d8d5")
    fig.text(0.005, -0.03, f"Totals over 16 documents, about {round(count, -2):,} pages. Fewer is better in every panel.", color=SOFT)
    fig.tight_layout()
    fig.savefig(docs / "comparison.png", dpi=170, bbox_inches="tight", facecolor="white")
    print(data)


def rows(doc, m):
    with open(out / f"{doc}-{m}.csv") as f:
        return [{k: float(v) for k, v in r.items()} for r in csv.DictReader(f)]


def spread(doc, method, first, ax):
    """Two pages side by side, with widows and orphans framed and short pages marked."""
    pdf, data = fitz.open(out / f"{doc}-{method}.pdf"), rows(doc, method)
    width, gap = pdf[0].rect.width, 14
    for k in (0, 1):
        page, r = pdf[first - 1 + k], data[first - 1 + k]
        pix = page.get_pixmap(dpi=130)
        x0 = k * (width + gap)
        image = plt.imread(_png(pix))
        ax.imshow(image, extent=(x0, x0 + width, page.rect.height, 0), interpolation="lanczos")
        ax.add_patch(plt.Rectangle((x0, 0), width, page.rect.height, fill=False, ec="#d8d8d5", lw=0.6))
        lines = sorted((l["bbox"] for b in page.get_text("dict")["blocks"] for l in b.get("lines", [])),
                       key=lambda b: b[1])
        body = [b for b in lines if b[3] < page.rect.height - 50]
        for flag, box in ((r["widow"], body[0]), (r["orphan"], body[-1])):
            if flag:
                ax.add_patch(plt.Rectangle((x0 + 58, box[1] - 1), width - 116, box[3] - box[1] + 2, fill=False, ec=ORANGE, lw=1.6))
        if r["short"] > 0.9 * r["baseline"] and not r["authorend"]:
            y = body[-1][3]
            ax.add_patch(plt.Rectangle((x0 + 62, y + 2), width - 124, r["short"] - 2, fc=ORANGE, alpha=0.35, ec="none"))
    ax.set_xlim(-2, 2 * width + gap + 2)
    ax.set_ylim(pdf[0].rect.height + 2, -2)
    ax.axis("off")


def _png(pix):
    import io
    return io.BytesIO(pix.tobytes("png"))


def pages(doc="frank-r", first=57):
    fig, axes = plt.subplots(1, 3, figsize=(15, 3.6))
    for ax, m in zip(axes, ("plain", "nowidow", "totalfit")):
        spread(doc, m, first, ax)
        ax.set_title(NAMES[m], fontsize=11, color=INK)
    fig.text(0.13, 0.04, f"Frankenstein, pages {first} and {first + 1}. Framed: a widow or an orphan. "
             "Shaded: a line missing at the foot of the page.", color=SOFT, fontsize=10)
    fig.savefig(docs / "pages.png", dpi=150, bbox_inches="tight", facecolor="white")


chart()
pages(first=int(sys.argv[3]) if len(sys.argv) > 3 else 57)
