# z.fn_BuildQueryMergeTable

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1030%20Functions/z.fn_BuildQueryMergeTable.sql)

## Purpose and behavior

Builds a metadata-driven `MERGE` script template and its component key, insert, and update clauses for an existing table in the current database. Use it when preparing a data initialization or synchronization script; review the returned template and replace the `--<<YourQuery>>` placeholder in the `s` CTE before executing it.

- Match keys default to the target table's primary key. Pass comma-separated column names in `@PrimaryKeys` to override the match keys, or in `@ExcludedColumns` to omit columns from the generated statement. Supply raw column names without SQL brackets; leading and trailing spaces around each name are trimmed.
- Computed columns and `rowversion` (`timestamp`) columns are always excluded.
- Set `@ForceIdentityColumnInsert = 0` to omit identity columns from the insert column and value lists. When `@ForceIdentityColumnInsert = 1` and the target table has an identity column, the generated `Query` wraps the `MERGE` statement with `set identity_insert ... on;` and `set identity_insert ... off;`.
- All generated table and column references are quoted with `quotename`, so reserved words and identifiers containing special characters or embedded brackets remain valid.
- Legacy LOB columns (`image`, `text`, `ntext`) are cast to `varbinary(max)`, `varchar(max)`, or `nvarchar(max)` in `UpdateWhereClause` so inequality comparisons compile.
- When no updatable non-key columns remain (`ContainNoneKeyColumn = 0`), the `when matched` update clause is omitted.

## Parameters and defaults

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@TargetTableName` | `nvarchar(300)` | Required | Target table name resolvable by `object_id` in the current database (for example, `N'dbo.Orders'`). |
| `@ForceIdentityColumnInsert` | `bit` | `1` | When `1`, includes identity columns in the insert lists and wraps the `MERGE` with `SET IDENTITY_INSERT ON/OFF` when an identity column exists. When `0`, omits identity columns from inserts. |
| `@PrimaryKeys` | `nvarchar(max)` | `null` | Optional comma-separated list of unbracketed column names to use as the `MERGE` join key instead of the table's primary key. |
| `@ExcludedColumns` | `varchar(max)` | `null` | Optional comma-separated list of unbracketed column names to exclude from keys, inserts, and updates. |

## Results and side effects

Inline table-valued function returning one row with the generated template and its components:

| Column | Type | Description |
| --- | --- | --- |
| `Query` | `nvarchar(max)` | Complete `MERGE` script template containing the `--<<YourQuery>>` source placeholder, or `NULL` if the target table cannot be resolved or has no key/insert columns. |
| `TargetTableName` | `nvarchar(max)` | Bracket-quoted two-part target table name (`[schema].[table]`). |
| `HasIdentity` | `int` | `1` if an included column is an identity column, `0` if not, or `NULL` when no columns match. |
| `ContainNoneKeyColumn` | `int` | `1` if at least one non-key, non-identity updatable column is present; otherwise `0`. |
| `MergeKey` | `nvarchar(max)` | `ON` predicate joining `s` and `t` on the resolved key columns. |
| `InsertColumnList` | `nvarchar(max)` | Comma-separated quoted column list for `INSERT`. |
| `InsertValueList` | `nvarchar(max)` | Comma-separated `s.<column>` list for `VALUES`. |
| `UpdateWhereClause` | `nvarchar(max)` | Null-safe change-detection predicate for `WHEN MATCHED AND (...)`, or `NULL` when no updatable non-key columns exist. |
| `UpdateValueList` | `nvarchar(max)` | Comma-separated `t.<column> = s.<column>` assignment list for `UPDATE SET`, or `NULL` when no updatable non-key columns exist. |

The function only reads metadata and returns SQL text; it does not execute the generated script or modify any table.

## Transactions, permissions, and limits

- Catalog visibility follows the caller's permissions on the target table and [z.v_Objects](z.v_Objects.md).
- Inspect and replace `--<<YourQuery>>` before executing `Query`; the generated `MERGE` does not include a `WHEN NOT MATCHED BY SOURCE` delete clause.

## Example

```sql
select	TargetTableName, HasIdentity, ContainNoneKeyColumn, Query
from z.fn_BuildQueryMergeTable
(
	N'dbo.Orders',
	default,
	null,
	'ModifiedAt, ModifiedBy'
);
```

## Dependencies

- [z.v_Objects](z.v_Objects.md)
- Built-in functions: `object_id`, `string_split`, `string_agg`, `quotename`.
