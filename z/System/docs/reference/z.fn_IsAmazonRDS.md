# z.fn_IsAmazonRDS

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_IsAmazonRDS.sql)

## Purpose and behavior

Checks whether the current SQL Server instance appears to be hosted on Amazon RDS. It returns `1` when `@@servername` matches `'EC2AMAZ%%'` and `object_id('rdsadmin.dbo.rds_configuration')` is not `NULL`.

Use [z.fn_IsHostedDatabase](z.fn_IsHostedDatabase.md) when you want to check for either Amazon RDS or Azure SQL hosting.

## Parameters and defaults

This function takes no parameters.

## Results and side effects

Returns `bit`: `1` if the Amazon RDS heuristic matches, otherwise `0`. No writes or side effects.

## Transactions, permissions, and limits

- This check is heuristic: custom server naming or restricted metadata visibility on `rdsadmin` can cause an Amazon RDS instance to return `0`.

## Example

```sql
select z.fn_IsAmazonRDS() as IsAmazonRDS;
```

## Dependencies

None. Uses built-in `@@servername` and `object_id`. Called by [z.fn_IsHostedDatabase](z.fn_IsHostedDatabase.md).
