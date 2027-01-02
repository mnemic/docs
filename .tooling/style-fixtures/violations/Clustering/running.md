# Running a cluster

Available in: **Mnemic Enterprise**, license capability `cluster`.

This page lists what an operator of a cluster does from day to day, with the reason for each step and what you can do instead when one fails.

## Readiness

Available in: **Mnemic Enterprise**, license capability `cluster`.

A server is ready once it holds the data.

```shell
curl --silent --fail http://127.0.0.1:5151/health/ready
```
