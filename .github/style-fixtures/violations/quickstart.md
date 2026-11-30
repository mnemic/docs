# Quickstart

Start a server and run a first program.

```shell
docker run --rm --name mnemic --publish 127.0.0.1:5150:5150 --env MNEMIC_ROOT_PASSWORD=change-this ghcr.io/mnemic/mnemic:1
```

```go title="main.go"
func main() {
	for _, product := range products {
		for _, tag := range product.Tags {
			fmt.Println(product.Sku, product.Name, tag) // 93 characters, which its tabs take past 100
		}
	}
}
```

```mql
FROM [Shop].[Products]
```

```go title="products.go"
rows, err := shop.Query(ctx, "FROM [Shop].[Products] WHERE [Price] < 10")
rows, err = shop.Query(ctx, `
	FROM [Shop].[Products]
	WHERE [Price] < 10 ORDER BY [Sku]`)
```

```bash
docker logs mnemic 2>&1 | grep -o 'certificate fingerprint [0-9A-F]*' | cut -d ' ' -f 3
```

```powershell
Remove-Item -Recurse -Force data
```
