# z.fn_ResolveDatabaseName

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_ResolveDatabaseName.sql)

## Purpose and behavior

Resolves a `@DatabaseName` parameter to the canonical `sysname` of an existing, online, accessible database on the local SQL Server instance.

- When `@DatabaseName` is `NULL`, returns `db_name()` (strict null-only defaulting).
- For non-null inputs, checks bracket-quoted identifiers (`[...]`) first by unquoting valid `]]` escapes and matching the unquoted name (up to 128 characters) against `sys.databases` with exact byte length (`datalength`), `state = 0` (online), and `has_dbaccess(name) = 1`.
- If no bracketed match is found, falls back to an exact-length unquoted match (up to 128 characters) against `sys.databases` with `state = 0` and `has_dbaccess(name) = 1`.

## Parameters and defaults

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@DatabaseName` | `nvarchar(max)` | Required (`NULL` allowed) | Target database name (unquoted or bracket-quoted), or `NULL` for the current database. |

## Results and side effects

Returns `sysname` containing the resolved database name from `sys.databases` (or `db_name()` for `NULL` input).

- Returns `NULL` for empty or whitespace-only strings, malformed bracketed names, names exceeding 128 characters, unknown databases, or databases that are offline or inaccessible to the caller.
- Read-only; no writes or side effects.

## Transactions, permissions, and limits

- Resolution depends on the caller's metadata visibility on `sys.databases` and `has_dbaccess(name)`.

## Example

```sql
select	z.fn_ResolveDatabaseName(null) as CurrentDb,
		z.fn_ResolveDatabaseName(N'[master]') as MasterDb,
		z.fn_ResolveDatabaseName(N'NonExistentDb') as MissingDb;
```

## Dependencies

- System catalog view: `sys.databases`
- Built-in functions: `db_name`, `has_dbaccess`
