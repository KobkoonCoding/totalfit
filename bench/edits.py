"""Edit a document 16 times with one run each, as an author does.

python bench/edits.py [--out DIR]     (after texts.py)

Every edit adds a sentence further down. At the end the document must settle
within five runs, and the text must be the same as without the package.
"""
import argparse
import subprocess
import sys
from pathlib import Path

from run import DOCS, HERE, METHODS, TEXTS, compile_one, environment, is_miktex

ap = argparse.ArgumentParser()
ap.add_argument("--out", type=Path, default=HERE / "out" / "edits")
out = ap.parse_args().out.resolve()
out.mkdir(parents=True, exist_ok=True)
text = (TEXTS / "time.tex").read_text(encoding="utf-8").split("\n\n")
env, flags = environment(None), ["-disable-installer"] if is_miktex() else []
job = out / "edited"
for old in out.glob("edited.*"):
    old.unlink()
for k in range(17):
    words = list(text)
    for j in range(k):
        i = 15 + 17 * j
        while words[i].startswith("\\"):
            i += 1
        words[i] += f" This sentence came with edit {j + 1}."
    (TEXTS / "changing.tex").write_text("\n\n".join(words), encoding="utf-8", newline="\n")
    preamble = DOCS["time"][1]
    job.with_suffix(".tex").write_text(
        f"{preamble}\n\\usepackage{{pagemeasure}}\\usepackage{{totalfit}}\n\\begin{{document}}\n"
        f"\\input{{{(TEXTS / 'changing.tex').as_posix()}}}\n\\end{{document}}\n", encoding="utf-8")
    runs = 5 if k == 16 else 1
    for n in range(runs):
        subprocess.run(["lualatex", *flags, "-interaction=nonstopmode", "edited.tex"], cwd=out, env=env,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=600)
        log = job.with_suffix(".log").read_text(encoding="utf-8", errors="replace")
        if k == 16 and "plan is stable" in log:
            break
    used = next((l for l in log.splitlines() if "used:" in l), "")
    print(f"edit {k:2}: {used.replace('Package totalfit: ', '')}", flush=True)
settled = "plan is stable" in log
DOCS["edited"] = ("changing", DOCS["time"][1])
METHODS["plain"] = ""
compile_one("edited", "plain", out, env, flags)
same = subprocess.run([sys.executable, HERE / "check_text.py", out / "edited-plain.pdf", job.with_suffix(".pdf")]).returncode == 0
print(f"settled after {n + 1} runs: {settled}; same text: {same}")
sys.exit(not (settled and same))
