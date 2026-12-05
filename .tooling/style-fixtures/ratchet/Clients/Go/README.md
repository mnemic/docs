# Go client

The Go client sends MQL to a Mnemic server and reads the answers.

```go
shop, err := mnemic.Connect(ctx, "tcps://sa:change-this-local-password@localhost:5150/shop?fingerprint=" + fingerprint)
```
