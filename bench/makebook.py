"""Make a book-like text: chapters on new pages, figures and footnotes at fixed
intervals. The figures are empty frames; the notes repeat words of the text."""
import re


def make_book(text, skip=0, take=300, fig=12, note=6, chapter=0, width=8):
    P = text.split("\n\n")[skip:skip + take]
    plain = lambda p: not p.startswith("\\") and "\\" not in p
    pool = [p for p in P if plain(p) and 80 < len(p)]
    where, height = ["tbp", "htbp", "t", "htbp", "b"], [3.0, 5.0, 2.5, 6.5, 4.0]
    out, long, figs = [], 0, 0
    for i, p in enumerate(P):
        p = re.sub(r"^\\section\*\{(.*)\}$", r"\\chapter{\1}", p.replace("\n", " ")) if p.startswith("\\section*") else p
        if chapter and i % chapter == 0 and not p.startswith("\\chapter"):
            out.append(r"\chapter{Part %d of the test text}" % (i // chapter + 1))
        if plain(p) and len(p) > 250:
            long += 1
            if long % note == 0:
                words = pool[(long * 7) % len(pool)].split()[: 8 + (long * 5) % 34]
                j = p.find(". ", len(p) // 2)
                if j > 0:
                    p = p[: j + 1] + r"\footnote{" + " ".join(words).rstrip(".,;:") + ".}" + p[j + 1:]
        out.append(p)
        if plain(p) and long and long % fig == 0 and len(p) > 250:
            out.append("\\begin{figure}[%s]\\centering\\fbox{\\rule{0pt}{%.1fcm}\\hspace{%dcm}}\\caption{Test figure}\\end{figure}"
                       % (where[figs % 5], height[figs % 5], width)); figs += 1
    return "\n\n".join(out) + "\n"
