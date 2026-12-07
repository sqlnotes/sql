# z.usp_SyncGetTableSchema

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_SyncGetTableSchema.sql)

## Purpose and behavior

Returns column metadata for a table in a local database, including formatted SQL data types, primary-key ordinals, read-only/identity/computed/timestamp flags, and leading enabled unfiltered rowstore index details. `z.usp_SyncGenerateConfig` and `z.usp_SyncGenerateScripts` use this result set to build source projections, target table DDL, interface views, and merge triggers.

## Parameters and defaults

```text
@DatabaseName nvarchar(128) = null
@TableName nvarchar(256)
```

- `@DatabaseName`: Local database to inspect. When `null`, inspects the current database.
- `@TableName`: Required table name (resolved via `object_id(@TableName)` in `@DatabaseName`). Throws error `50000` if null or blank.

## Results and side effects

No database modifications. Returns one row per column from `sys.all_columns` (or 0 rows if `@TableName` does not exist in `@DatabaseName`) with the following columns:

| Column | Description |
|---|---|
| `ObjectID` | Table `object_id` (`int`). |
| `SchemaName` | Schema name of the table. |
| `ObjectName` | Object name of the table. |
| `ColumnName` | Column name. |
| `ColumnID` | Column ID (`int`). |
| `PrimaryKeyOrder` | 1-based key ordinal in the primary key, or `0` if not part of the primary key. |
| `DataLength` | Raw `sys.all_columns.max_length` (`smallint`). |
| `DataType` | Formatted system type with length/precision/scale (`timestamp` is formatted as `binary(8)`). |
| `IsNullable` | `1` if nullable, `0` otherwise (`bit`). |
| `ReadOnly` | `1` for identity, computed, or `timestamp` columns (`bit`). |
| `CollationName` | Column collation name, if applicable. |
| `IsIdentity` | `1` if identity column (`bit`). |
| `IsComputed` | `1` if computed column (`bit`). |
| `ComputedColumnDefinition` | Computed expression with ` persisted` suffix when persisted, or `null`. |
| `IsTimestamp` | `1` if `system_type_id = type_id(N'timestamp')` (`bit`). |
| `SystemType` | Base system type name. |
| `UserType` | User/alias type name. |
| `MaxLength` | Raw `sys.all_columns.max_length` (`smallint`). |
| `DataTypeByUserType` | Formatted user type name with length/precision/scale. |
| `IsLeadingIndexKey` | `1` if the column is `key_ordinal = 1` of an enabled, non-hypothetical, unfiltered clustered or nonclustered index (`bit`). |
| `LeadingIndexName` | Name of the first matching leading index (ordered by `type`, `index_id`), or `null`. |

## Transactions, permissions, and limits

Sets `nocount on` and executes a read-only query in `@DatabaseName` via `z.usp_SyncExecuteSQL` (no transaction started). Supports only local same-instance databases.

Requires `EXECUTE` on `z.usp_SyncExecuteSQL` and metadata visibility (`VIEW DEFINITION`) on the inspected table.

## Example

```sql
exec z.usp_SyncGetTableSchema
	@DatabaseName = N'SourceDB',
	@TableName = N'dbo.Orders';
```

## Dependencies

`z.usp_SyncExecuteSQL`.
