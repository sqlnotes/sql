# z.v_CheckConstraints

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1020%20Views/z.v_CheckConstraints.sql)

## Purpose and behavior

Exposes check-constraint definitions in the current database along with their parent table, parent column (for column-level checks), and disabled, system-named, and trust flags. Returns one row per check constraint in `sys.check_constraints`.

## Columns and defaults

| Column | Source / derivation |
| --- | --- |
| ObjectID | `cc.object_id` |
| SchemaName | `object_schema_name(cc.object_id)` |
| CheckConstraintName | `cc.name` |
| ParentObjectID | `cc.parent_object_id` |
| ParentObjectName | `object_name(cc.parent_object_id)` |
| ParentColumnName | `col_name(cc.parent_object_id, cc.parent_column_id)` (NULL for table-level check constraints) |
| Definition | `cc.definition` |
| IsDisabled | `cc.is_disabled` |
| IsSystemNamed | `cc.is_system_named` |
| IsNotTrusted | `cc.is_not_trusted` |

## Constraints and operational limits

- Read-only projection over `sys.check_constraints`; opens no transactions.
- Caller metadata visibility governs which constraints appear.
- `ObjectID` and `ParentObjectID` are current-database object IDs, not portable identifiers.
- Raw name fields (`SchemaName`, `CheckConstraintName`, `ParentObjectName`, `ParentColumnName`) retain unquoted catalog values for comparisons; apply `quotename()` before interpolating them into generated SQL.

## Example

```sql
select SchemaName, ParentObjectName, CheckConstraintName, ParentColumnName, Definition, IsDisabled, IsNotTrusted
from z.v_CheckConstraints
where IsDisabled = 1 or IsNotTrusted = 1
order by SchemaName, ParentObjectName, CheckConstraintName;
```

## Dependencies

SQL Server catalog view `sys.check_constraints`.
