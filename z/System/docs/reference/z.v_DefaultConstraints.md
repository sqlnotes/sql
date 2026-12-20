# z.v_DefaultConstraints

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1020%20Views/z.v_DefaultConstraints.sql)

## Purpose and behavior

Exposes default-constraint definitions in the current database along with their parent table, parent column, system-named flag, and Schema Z expected conventional name. Returns one row per default constraint in `sys.default_constraints`.

## Columns and defaults

| Column | Source / derivation |
| --- | --- |
| ObjectID | `d.object_id` |
| SchemaName | `object_schema_name(d.object_id)` |
| DefaultName | `d.name` |
| ExpectedDefaultName | `z.fn_GetExpectedName('Default', SchemaName, ParentObjectName, ParentColumnName, null, null)` |
| ParentObjectID | `d.parent_object_id` |
| ParentColumnID | `d.parent_column_id` |
| ParentObjectName | `object_name(d.parent_object_id)` |
| ParentColumnName | `col_name(d.parent_object_id, d.parent_column_id)` |
| Definition | `d.definition` |
| IsSystemNamed | `d.is_system_named` |

## Constraints and operational limits

- Read-only projection over `sys.default_constraints`; opens no transactions.
- Caller metadata visibility governs which constraints appear.
- `ObjectID` and `ParentObjectID` are current-database object IDs, not portable identifiers.
- Raw name fields (`SchemaName`, `DefaultName`, `ParentObjectName`, `ParentColumnName`) retain unquoted catalog values for comparisons; apply `quotename()` before interpolating them into generated SQL.

## Example

```sql
select SchemaName, ParentObjectName, ParentColumnName, DefaultName, ExpectedDefaultName, Definition
from z.v_DefaultConstraints
where DefaultName <> ExpectedDefaultName
order by SchemaName, ParentObjectName, ParentColumnID;
```

## Dependencies

[z.fn_GetExpectedName](z.fn_GetExpectedName.md) and SQL Server catalog view `sys.default_constraints`.
