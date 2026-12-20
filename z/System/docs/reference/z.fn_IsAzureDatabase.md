# z.fn_IsAzureDatabase

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_IsAzureDatabase.sql)

## Purpose and behavior

Identifies Azure SQL Database and Azure SQL Managed Instance by checking `serverproperty('EngineEdition')` for values `5` (Azure SQL Database) or `8` (Azure SQL Managed Instance). Use it so callers can select hosted-database behavior where server-level features differ from self-managed SQL Server.

See Microsoft's [SERVERPROPERTY EngineEdition values](https://learn.microsoft.com/en-us/sql/t-sql/functions/serverproperty-transact-sql) for the full list of edition codes. Use [z.fn_IsHostedDatabase](z.fn_IsHostedDatabase.md) to check for either Azure SQL or Amazon RDS.

## Parameters and defaults

This function takes no parameters.

## Results and side effects

Returns `bit`: `1` for Azure SQL Database (`EngineEdition = 5`) and Azure SQL Managed Instance (`EngineEdition = 8`); `0` for all other engine editions, including SQL Server running on an Azure VM. No writes or side effects.

## Example

```sql
select z.fn_IsAzureDatabase() as IsAzureDatabase;
```

## Dependencies

None. Uses built-in `serverproperty('EngineEdition')`. Called by [z.fn_IsHostedDatabase](z.fn_IsHostedDatabase.md).
