# Clean fixture

This page and its siblings follow every rule the style lint checks, so the lint reports nothing for them.

A guide's sentence may run to forty words and no further, so this one stops at that limit, counting every word the reader meets on the way, including the short ones and the long ones, and then it ends here.

Sentence one is short, yet this paragraph keeps on going. Sentence two is short, yet this paragraph keeps on going. Sentence three is short, yet this paragraph keeps on going. Sentence four is short, yet this paragraph keeps on going. Sentence five is short, yet this paragraph keeps on going. Sentence six is short, yet this paragraph keeps on going. Sentence seven is short, yet this paragraph keeps on going. Sentence eight is short, yet this paragraph keeps on going. Sentence nine is short, yet this paragraph keeps on going. Sentence ten is short, yet this paragraph keeps on going. Sentence eleven is short, yet this paragraph keeps on going. Sentence twelve is short, and here the paragraph stops.

The first sentence of this pair is short enough on its own, well inside the limit a guide sets for any sentence it holds. `RunTx` starts the second sentence, and a code span that opens a sentence after a full stop still splits the pair in two.

A link closes this sentence of twenty-odd words, which a reader takes in at once before the next one begins ([queries](MqlReference/queries.md)). [Queries](MqlReference/queries.md) opens the next sentence, which the lint counts on its own, as a reader would, and finds inside the limit.

`PIN(@id, @revision)` reads a pinned reference, and a collection that declares `PINNED REFERENCES` keeps its references pinned.

Pin the image to a release tag, so an upgrade happens only when you choose it.

The server's certificate has a fingerprint, the SHA-256 of its public key, which stays the same when the certificate is renewed.

The image is included, and the option is used to set the timeout.

| Option | Meaning |
| --- | --- |
| `timeout` | A table cell's sentence may run to forty words, as a guide's may, so this cell keeps going with clause after clause about the pool, the connection, the statement and the retry, and then it stops right here, at forty. |
| `separator` | Two sentences in one cell count apart. The second one is short. A code span such as `a; b` holds no semicolon of the prose. |
| `message` | `A cell that is one code span shows what a program prints as it prints it; its words, past forty of them, are no sentence of the guide, so neither its length nor its semicolon counts, however long the message the server answers with runs.` |

- A list item is a paragraph of its own, and a short one passes.
- A second item passes too.

A statement fails when it meets one of these:

- a URL that is empty or does not parse;
- a fingerprint that is not 64 hexadecimal digits;
- a database that does not exist.

Text &amp; code may hold an HTML entity, whose semicolon joins no clauses, and `SET [Stock] = 1; COMMIT` keeps its own inside code.

## Common mistakes

- Leaving the database name out of the URL makes the connection fail with `DATABASE_NOT_FOUND`.

## See also

- [Quickstart](quickstart.md) — start a server and run a first program.
- [Queries](MqlReference/queries.md)
- [The wire protocol](Protocol/framing.md): how a frame is laid out.
