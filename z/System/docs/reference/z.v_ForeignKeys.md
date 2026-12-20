# z.v_ForeignKeys

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1020%20Views/z.v_ForeignKeys.sql)

## Purpose and behavior

Exposes foreign-key definitions in the current database with parent and referenced tables, comma-delimited quoted column lists, referential actions, status flags, and Schema Z expected conventional names. Returns one row per foreign key in `sys.foreign_keys`.

## Columns and defaults

| Column | Source / derivation |
| --- | --- |
| ObjectID | `fk.object_id` |
| SchemaName | `object_schema_name(fk.object_id)` |
| ForeignKeyName | `fk.name` |
| ExpectedForeignKeyName | `z.fn_GetExpectedName('ForeignKey', ParentSchemaName, ParentTableName, ParentColumns, ReferencedSchemaName, ReferencedTableName)` |
| ParentObjectID | `fk.parent_object_id` |
| ParentTableName | `object_name(fk.parent_object_id)` |
| ReferenceObjectID | `fk.referenced_object_id` |
| ReferencedSchemaName | `object_schema_name(fk.referenced_object_id)` |
| ReferencedTableName | `object_name(fk.referenced_object_id)` |
| ParentColumns | Comma-delimited `quotename()` parent column list ordered by `constraint_column_id` (`nvarchar(max)`) |
| ReferencedColumns | Comma-delimited `quotename()` referenced column list ordered by `constraint_column_id` (`nvarchar(max)`) |
| DeleteAction | `fk.delete_referential_action_desc` |
| UpdateAction | `fk.update_referential_action_desc` |
| IsSystemNamed | `fk.is_system_named` |
| IsDisabled | `fk.is_disabled` |
| IsNotTrusted | `fk.is_not_trusted` |

## Constraints and operational limits

- Read-only projection over `sys.foreign_keys` and `sys.foreign_key_columns`; opens no transactions.
- Caller metadata visibility governs which foreign keys appear.
- `ObjectID`, `ParentObjectID`, and `ReferenceObjectID` are current-database object IDs, not portable identifiers.
- `ParentColumns` and `ReferencedColumns` already delimit each column identifier with `quotename()`, safely handling reserved words, spaces, Unicode, and embedded closing brackets. Raw name fields (`SchemaName`, `ForeignKeyName`, `ParentTableName`, `ReferencedSchemaName`, `ReferencedTableName`) retain unquoted catalog values.

## Example

```sql
select SchemaName, ParentTableName, ForeignKeyName, ExpectedForeignKeyName, ParentColumns, ReferencedSchemaName, ReferencedTableName, ReferencedColumns, DeleteAction, UpdateAction
from z.v_ForeignKeys
order by SchemaName, ParentTableName, ForeignKeyName;
```

## Dependencies

[z.fn_GetExpectedName](z.fn_GetExpectedName.md) and SQL Server catalog views `sys.foreign_keys`, `sys.foreign_key_columns`.
