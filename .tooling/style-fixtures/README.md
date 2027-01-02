# Style lint fixtures

Each folder here is a small manual that [`../scripts/Test-DocsStyleFixtures.ps1`](../scripts/Test-DocsStyleFixtures.ps1) runs the style lint over. The lint never reads these pages when it checks the manual, since their path starts with `.tooling`.

| Tree | What the self-test expects |
|---|---|
| `clean/` | No failure and no baseline. Every page holds the allowed form of a rule next to its limit: a 40-word guide sentence, a 100-column code line, a `generated` fence past 100 characters, a wide line in the release notes, MQL's `PIN` and `PINNED`, pinned references beside text about TLS, an anchor that keeps an old pinning heading's links alive, an alert kept apart from the next by text, links to all seven clients' pages, a 25-word opening sentence, a 40-word table cell, a longer cell that is one code span, as a printed message is, list items that end with a semicolon and an HTML entity's, a command with one flag a line beside a pipeline and PowerShell's operators, MQL one clause a line beside a one-clause string and a `generated` fence, See also on every client topic page, and the edition marker on a page, on a section and on a section that needs another capability, with the badge in a row and in an item. |
| `violations/` | Exactly the `path:line: rule` lines of [`violations/expected.txt`](violations/expected.txt), one for each violation the pages hold, and nothing else. `security.md` calls the fingerprint a pin in each place the lint reads: a sentence whose TLS word stands in the sentence before, a code span, table rows, a heading and code lines. `editions.md` holds each fault of the edition marker and the badge, `Clustering/` a page without a marker and one that repeats it, and `licensing.md` a malformed one. The baseline directory holds only the README the lint writes, so every violation is new. |
| `ratchet/` | No failure against its committed baseline, which `-UpdateBaseline` rewrites byte for byte on every platform, since one entry holds letters whose case maps differ between hosts. The self-test then edits copies of it: one new long sentence, a heading after See also, lines moved, a violation edited, edited only in the case of its letters, fixed or moved to another page, `-RequireZero` and `-RequireZeroFor`, a `generated` fence, no baseline at all, and a relative `-Root` from another location. It also builds small manuals of its own, in which a client link, an alert's body or a retired heading fixed on one page must not cover the same violation on another. |

Run it from the manual's root:

```powershell
pwsh .tooling/scripts/Test-DocsStyleFixtures.ps1
```

When a rule changes, change its case here in the same commit: a violation in `violations/` with its line in `expected.txt`, and its allowed form in `clean/`. After a change to how the lint keys a violation, rewrite the ratchet's baseline with `pwsh .tooling/scripts/Test-DocsStyle.ps1 -Root .tooling/style-fixtures/ratchet -UpdateBaseline`.
