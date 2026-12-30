# totalfit

All page breaks of a document chosen together, for LuaLaTeX. **Prototype.**

TeX looks at a whole paragraph before it breaks it into lines, but it breaks
pages one at a time. This package records the main text, tries every paragraph
one line shorter and one line longer, and finds the page breaks with the least
total cost by dynamic programming. The next run of LuaLaTeX applies the plan.

![Widows and orphans, uneven pages and very loose lines for six methods](docs/comparison.png)

![Two pages of Frankenstein with LaTeX defaults, with penalties at 10000, and with totalfit](docs/pages.png)

## Use

Needed: LuaLaTeX with LaTeX of June 2022 or later, and the package `iftex`. Put
`totalfit.sty`, `totalfit.lua` and `totalfit-solver.lua` next to your document
or into your local `texmf` tree.

```latex
\documentclass{book}
\usepackage{totalfit}
\begin{document}
\chapter{One}
Many paragraphs of text.
\end{document}
```

Run LuaLaTeX until the log says `Package totalfit: plan is stable`: two runs for
plain text, up to seven with contents, references and figures. The plan is kept
in `\jobname.tfp`; delete it to start again.

| Option | Meaning |
|---|---|
| `off` | leave all pages to LaTeX |
| `frozen` | use the plan of the last run without making a new one, for final proofs |
| `maxlonger`, `maxshorter` | lines a paragraph may gain or lose; only the default 1 is tested |
| `pageweight` | weight of bad pages against loose lines (default 25) |
| `changecost` | cost of changing a paragraph at all (default 2000) |
| `maxbadness` | no changed paragraph gets a line with a higher badness (default 800) |
| `stretch` | extra `\emergencystretch` for longer paragraphs (default 30pt) |
| `patience` | plans to try before unsettled parts are left to LaTeX (default 2; at most 8 while page references still change) |

## What it does with the pages

- A page costs what a line costs in TeX's paragraphs: a constant plus the badness,
  squared, plus the square of the penalty at the break.
- A changed paragraph gets no line with a badness above 800 and no last line
  shorter than a fifth of the line width, unless it had one before.
- LaTeX places the floats. The height they leave on each page is measured, and
  the breaks are chosen again until nothing changes. If some pages still
  change after two plans, or after eight while page references also change, LaTeX
  sets the document as usual from there to the next page break forced by the
  author, or to the end.
- When the text has changed, the old plan is used only up to the next planned page
  break after the change.
- The output routine of LaTeX is not changed.

## Limits

Tested: the classes `article`, `book`, `amsart` and `scrbook` (one document), one
and two columns, `\raggedbottom` and `\flushbottom`, displays, figures, footnotes
that fit on their page, `hyperref` and `microtype`.

A part of the document with `multicols` or `longtable` is left to LaTeX, from the
page break of the author before it to the next one after it. The other parts keep
their plan. An article without such page breaks is left to LaTeX as a whole.
`bench/parts.py` tests this with books of random words.

Footnotes are planned whole, on the page of their mark, so very long notes can
make pages short. Marginal notes do not count in the plan. Other boxes that break
over pages are not supported and not detected.

Tagged PDF is not tested; the package is meant to switch itself off when tagging
is active. All tests were run with MiKTeX 25.12 on Windows; TeX Live and Linux
are not tested.

## Results

16 documents, about 1,700 pages, the same microtype settings for all methods.
Three of the documents have figures and notes that a script inserted, and nine
are three books in three layouts. `bench/TESTS.md` has the rules, what changed on
the way, and the results that did not pass. `bench/report.txt` has the numbers for
each document.

totalfit is slower than the other methods, and in the second test it leaves more
pages a line short than most of them (59; LaTeX defaults 46, lua-widow-control
strict 32). LaTeX stretches 50 of the 59 to full height.

To repeat the results:

```sh
texlua tests/test-solver.lua .        # the optimizer against exhaustive search
python bench/texts.py                 # fetch and convert the texts
python bench/run.py                   # all documents and methods, a few minutes
python bench/run.py --jobs 1 --methods plain,totalfit      # run times
python bench/edits.py                 # 16 edits, one run each
python bench/parts.py                 # books with multicols and longtable
python bench/book.py path/to/main.tex # one book of your own, with and without totalfit
```

This needs Python 3.10 or later with PyMuPDF (and matplotlib for `figures.py`),
and the LaTeX packages microtype, geometry, hyperref, KOMA-Script, amscls,
luatex85, xypic, caption, footmisc and lua-widow-control 3.0.1. `run.py` ends with
an error code because one rule does not hold for the document `hardy`; see
`TESTS.md`.

## Earlier work

The method is not new.

- M. F. Plass, *Optimal pagination techniques for automatic typesetting systems*,
  PhD thesis, Stanford University, 1981.
- F. Mittelbach, *A general framework for globally optimized pagination*,
  DocEng 2016; and *A general LuaTeX framework for globally optimized
  pagination*, Computational Intelligence 35(2), 2019.
- M. Woliński, *Globally optimal page breaking with column balancing: a case
  study*, DocEng 2019, https://doi.org/10.1145/3342558.3345405.
- [lua-widow-control](https://ctan.org/pkg/lua-widow-control) by Max Chernoff
  removes widows and orphans page by page, in one run and in more formats.

## Licence

Copyright 2026 Kobkoon Janngam. This work may be distributed and/or modified
under the conditions of the LaTeX Project Public License, version 1.3c or later
(see `LICENSE`). This covers the package files and the files in `bench` and `tests`.
The test texts are not part of this repository.
