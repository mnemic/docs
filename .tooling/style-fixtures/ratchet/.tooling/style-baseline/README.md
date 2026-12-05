# Style baseline

Each file here lists the style violations one page of the manual held when it was baselined, at the page's path with `.txt` added. An entry is a violation's rule, a hash of its text and an excerpt. It names no line, so an edit elsewhere on the page keeps it. The lint passes a violation an entry covers and fails any other, so a page's violations can only fall.

Only `.tooling/scripts/Test-DocsStyle.ps1` writes these files: `-Prune` drops the entries of fixed violations and moves those of moved ones, and `-UpdateBaseline` accepts the pages as they are. [The ratchet](../STYLE.md#the-ratchet) says when each one applies.
