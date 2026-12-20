# z.fn_IsHostedDatabase

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1020%20Functions/z.fn_IsHostedDatabase.sql)

## Purpose and behavior

Reports whether the current SQL Server environment is recognized as a managed hosted database service by combining [z.fn_IsAmazonRDS](z.fn_IsAmazonRDS.md) and [z.fn_IsAzureDatabase](z.fn_IsAzureDatabase.md).

## Parameters and defaults

This function takes no parameters.

## Results and side effects

Returns `bit`: `1` when either [z.fn_IsAmazonRDS](z.fn_IsAmazonRDS.md) or [z.fn_IsAzureDatabase](z.fn_IsAzureDatabase.md) returns `1`; otherwise `0`. No writes or side effects.

## Transactions, permissions, and limits

- Inherits the Amazon RDS detection limits of [z.fn_IsAmazonRDS](z.fn_IsAmazonRDS.md) (server naming and metadata visibility on `rdsadmin`).
- Self-managed SQL Server on an IaaS VM (such as an Azure VM or Amazon EC2) returns `0`.

## Example

```sql
if z.fn_IsHostedDatabase() = 0
	print N'Self-managed SQL Server instance.';
```

## Dependencies

- [z.fn_IsAmazonRDS](z.fn_IsAmazonRDS.md)
- [z.fn_IsAzureDatabase](z.fn_IsAzureDatabase.md)
