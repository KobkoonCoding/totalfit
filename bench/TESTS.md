# The tests

## Methods and measures

Every document is set with six methods: LaTeX defaults (`plain`),
`\widowpenalty=\clubpenalty=10000` (`nowidow`), lua-widow-control 3.0.1 with its
three presets (`lwc`, `lwc-balanced`, `lwc-strict`) and `totalfit` with default
options. All use the same microtype settings. `pagemeasure.lua` measures the
finished pages and does not know the method. In two-column documents every
column is measured like a page. All runs were made with MiKTeX 25.12 on Windows.

- *Short*: 0.9 of a line or more is missing at the foot of the page.
- *Uneven*: short and, with a flush bottom, short by more than the page can
  stretch.
- *Very loose* lines: stretched, with a badness of 100 or more.

## Documents

**First test**, 11 documents: *Frankenstein*, *The Adventures of Sherlock Holmes*
(700 paragraphs) and *On the Origin of Species* (400 paragraphs), each in three
layouts (`r` one column, ragged bottom; `f` two-sided book, flush bottom; `t` two
columns), and the chapters `topology` and `categories` of the Stacks project. The
class of the Stacks chapters already sets both penalties to 10000.

**Second test**, 5 documents: chapters I to III of Hardy's *A Course of Pure
Mathematics* (`hardy`), the Stacks chapter `schemes`, and three prose texts in which
`makebook.py` inserted empty figures and generated footnotes (`koma`, `time`,
`two`). They had been compiled with plain LaTeX before, to see that they compile.

## Rules and results

The rules of each test were written before its pages were measured. Marked with
(+): added or changed later.

| Rule | Result |
|---|---|
| 1. Same characters as with plain LaTeX, same order of the running text, nothing below the page. Spaces, hyphens, digits and running heads are not compared | passed, all 16 |
| 2. The plan settles: within 5 runs in the first test, 12 in the second | **not passed** in the first test: `topology` needs 7, `categories` needs 6; passed in the second |
| 3. The free space of every page is what the plan predicted | **not passed**: right on 1,845 of the 1,848 pages and columns whose end the package chooses; three pages of `hardy` differ by 2.46pt |
| 4. Fewer widows and orphans than any method that does not forbid them | passed: 1 in all; the others 43 to 209 |
| 5. Not more uneven pages than any other method (+) | passed: first test 13, the others 17 to 189, second test 9, the others 10 to 45 |
| 6. Fewer very loose lines than lua-widow-control, default and (+) balanced | passed in the first test; **not passed** in the second: 12 against 11 with balanced |
| 7. A run takes at most 4 times as long as a plain run (median of the second test, one job at a time) | passed: 1.8; over all 16 documents the median is 2.2, the largest value 5.5 (`times.txt`, measured with version 0.6; the time column of `report.txt` was taken on a busy machine and is not used) |
| 8. After an edit, no change of the old plan is applied behind the next planned page break (+: the first wording was "behind the edit") | passed; `edits.py` makes 16 edits in a row |
| 9. The optimizer finds the same cost as exhaustive search on 1500 random cases | passed |

In the first test, totalfit leaves 94 pages short (LaTeX defaults 109,
lua-widow-control 81, 138 and 85); in the second 59 (46; 40, 57 and 32).

## What changed on the way

The first test was run with a first version. It gave no widows or orphans, 91
short and 4 uneven pages, and runs up to 9.6 times as long as a plain run. The
presets `balanced` and `strict` and the count of uneven pages were added after
these results were known. Later versions are faster, keep last lines from
becoming very short, handle floats, and leave overfull paragraphs alone.

The second test found bugs, and they were fixed before the final run: boxes and
running heads were treated as main text, page references made the plan invalid,
`\clearpage` and title pages were modelled wrongly, and figures could move back
and forth for ever. The document `hardy` could not be used at first, because
its prepared source had errors, and was run again after they were corrected.

So neither test is an unseen test any more. New documents are needed for the next
version.

## Version 0.8

`longtable` and `multicols` did not settle within 13 runs in version 0.7. Version
0.8 leaves the part of the document around them to LaTeX. `parts.py` tests this
with seven books of random words, and edits one of them. They settle in two or
three runs, and the text stays the same.

All 16 documents were run again. Every number for plain LaTeX and totalfit in
`report.txt` is the same as before, except the times, which were taken on a busy
machine.
