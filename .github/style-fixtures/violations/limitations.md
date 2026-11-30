# Limitations

This page lists what the server does not do in this release, with the reason for each limit and what you can do instead when you meet one of them.

A database holds at most 65,535 collections; a collection holds any number of documents.

| Limit | Value |
| --- | --- |
| Collections | A database holds at most this many collections, and the limit counts every collection it has ever held, the dropped ones too, since an identity is never reused while the database lives on its volume, and a restore from a backup keeps that count as well. |
| Fields | 1,024 a collection; a nested object counts as one. |

## See also

- [Quickstart](quickstart.md)
