# z.fn_SyncGetConfigName

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_SyncGetConfigName.sql)

## Purpose and parameters

Builds the standard [z.SyncConfig](z.SyncConfig.md) name for a table in a publication: `Pub<PublicationID>-<Schema>-<Table>`. [z.usp_SyncGenerateConfig](z.usp_SyncGenerateConfig.md) uses this naming convention so generated configs are uniquely named per publication and table.

```text
@PublicationID int
@TableName nvarchar(256)
```

Both parameters are required (no defaults). `@PublicationID` is the publication's integer identifier. `@TableName` accepts a one- to four-part SQL Server object name, quoted or unquoted.

## Practical use

```sql
select z.fn_SyncGetConfigName(1, N'sales.Orders');
-- Returns: Pub1-sales-Orders

select z.fn_SyncGetConfigName(1, N'Orders');
-- Returns: Pub1-dbo-Orders
```

## Result

Returns `nvarchar(300)`. Extracts the object name with `parsename(@TableName, 1)` and schema with `isnull(parsename(@TableName, 2), N'dbo')`, then returns `N'Pub' + isnull(cast(@PublicationID as nvarchar(20)), N'') + N'-' + <schema> + N'-' + <table>`.

Returns `NULL` when `@TableName` is `NULL`, empty, or invalid for `parsename`. When `@PublicationID` is `NULL` and `@TableName` is valid, the numeric portion is omitted (returning `Pub-<Schema>-<Table>`).

## Dependencies and limits

Pure string helper with no catalog reads or side effects. It does not verify that the publication or table exists, and it defaults an omitted schema to `dbo` rather than the caller's default schema.
