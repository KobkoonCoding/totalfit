"""Turn a plain text of Project Gutenberg into a LaTeX body.

Paragraphs are separated by blank lines. The words are not changed; _x_
becomes \\emph{x} and the special characters of TeX are escaped."""
import re


def esc(s):
    s = re.sub(r"\[Illustration[^\]]*\]", "", s, flags=re.S)
    s = s.replace("\\", r"\textbackslash{}")
    s = re.sub(r"([#$%&{}])", r"\\\1", s).replace("~", r"\textasciitilde{}").replace("^", r"\textasciicircum{}")
    s = re.sub(r"\b_([^_]+)_|_([^_]+)_\b|_([^_]+)_", lambda m: r"\emph{" + (m[1] or m[2] or m[3]) + "}", s)
    s = s.replace("_", r"\_").replace("--", "---").replace("“‘", "“\\,‘").replace("’”", "’\\,”")
    return re.sub(r"\s+", " ", s).strip()


def convert(t, start, chapter, most=0):
    """start, chapter: regular expressions; most: keep at most this many paragraphs."""
    t = t[t.index("*** START OF"):t.index("*** END OF")].split("\n", 1)[1]
    t = t[re.search(start, t, re.M).start():]
    out, n = [], 0
    for block in re.split(r"\n\s*\n", t):
        raw = block.strip("\n")
        if not raw.strip():
            continue
        lines = raw.split("\n")
        if re.match(chapter, raw.strip().split("\n")[0].strip()):
            out.append(r"\section*{" + esc(raw) + "}")
            continue
        if len(lines) > 1 and all(l.startswith("  ") for l in lines):      # verse
            out.append("\\begin{verse}\n" + "\\\\\n".join(esc(l) for l in lines) + "\n\\end{verse}")
            continue
        s = esc(raw)
        if re.fullmatch(r"[*\s]+", s):
            out.append(r"\begin{center}* * *\end{center}")
        elif s:
            out.append(s)
            n += 1
        if most and n >= most:
            break
    return "\n\n".join(out) + "\n"
