# z.v_Objects

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1020%20Views/z.v_Objects.sql)

## Purpose and behavior

Exposes one row per column of every catalog object in `sys.objects` joined with `sys.all_columns` in the current database. Provides formatted SQL type strings (both resolved system type and user type), primary-key ordinal position, nullability, read-only indicator, collation, identity metadata, computed-column expressions, and `timestamp`/`rowversion` flags.

## Columns and defaults

| Column | Source / derivation |
| --- | --- |
| ObjectID | `cast(o.object_id as int)` |
| SchemaName | `schema_name(o.schema_id)` |
| ObjectName | `o.name` |
| ObjectType | `o.type_desc` |
| ColumnID | `c.column_id` |
| ColumnName | `c.name` |
| PrimaryKeyOrder | `cast(isnull(ic.key_ordinal, 0) as int)` (`0` when not part of the primary key) |
| DataLength | `c.max_length` |
| DataType | Formatted SQL system type string with length/precision/scale (maps `timestamp` to `binary(8)`) |
| IsNullable | `cast(c.is_nullable as bit)` |
| ReadOnly | `1` when `IsIdentity = 1`, `IsComputed = 1`, or system type is `timestamp`; otherwise `0` |
| CollationName | `c.collation_name` |
| IsIdentity | `cast(c.is_identity as bit)` |
| IsComputed | `cast(c.is_computed as bit)` |
| ComputedColumnDefinition | `cc.definition` with `' Persisted'` appended when `cc.is_persisted = 1`, otherwise NULL |
| IsTimestamp | `1` when resolved system type is `timestamp`; otherwise `0` |
| SystemType | `type_name(c.system_type_id)` |
| UserType | `type_name(c.user_type_id)` |
| MaxLength | `c.max_length` |
| DataTypeByUserType | Formatted SQL type string using `type_name(c.user_type_id)` with length/precision/scale |
| IdentitySeedValue | `id.seed_value` (`sql_variant`, NULL for non-identity columns) |
| IdentityIncrementValue | `id.increment_value` (`sql_variant`, NULL for non-identity columns) |
| IdentityCurrentValue | `id.last_value` (`sql_variant`, NULL for non-identity columns) |

## Constraints and operational limits

- Read-only projection over SQL Server catalogs; opens no transactions.
- Caller metadata visibility governs which objects and columns appear.
- `ObjectID` is a current-database ID, not a portable identifier.
- Raw name fields (`SchemaName`, `ObjectName`, `ColumnName`) retain unquoted catalog values for comparisons; apply `quotename()` before interpolating them into generated SQL.

## Example

```sql
select ColumnID, ColumnName, DataType, IsNullable, PrimaryKeyOrder, IsIdentity, ReadOnly
from z.v_Objects
where SchemaName = N'dbo' and ObjectName = N'Orders'
order by ColumnID;
```

## Dependencies

SQL Server catalog views `sys.objects`, `sys.all_columns`, `sys.indexes`, `sys.index_columns`, `sys.computed_columns`, `sys.identity_columns`.
