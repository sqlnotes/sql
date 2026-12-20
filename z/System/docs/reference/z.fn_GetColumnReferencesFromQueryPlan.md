# z.fn_GetColumnReferencesFromQueryPlan

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_GetColumnReferencesFromQueryPlan.sql)

## Purpose and behavior

Extracts distinct column references from a SQL Server execution-plan XML document by querying all `ColumnReference` elements. Use it to inspect a plan you already have; it does not retrieve plans from the plan cache or reconstruct every reference in the original SQL text.

## Parameters and defaults

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@ExecutionPlan` | `xml` | Required | SQL Server Showplan XML value to inspect. |

## Results and side effects

Inline table-valued function returning distinct rows for every `ColumnReference` node that has non-null `Database`, `Schema`, `Table`, and `Column` attributes:

| Column | Type | Description |
| --- | --- | --- |
| `ServerName` | `nvarchar(200)` | Referenced server name, or `NULL` when absent in the plan. |
| `DatabaseName` | `nvarchar(200)` | Referenced database name (non-null). |
| `SchemaName` | `nvarchar(200)` | Referenced schema name (non-null). |
| `ObjectName` | `nvarchar(200)` | Referenced table or object name (non-null). |
| `ColumnName` | `nvarchar(200)` | Referenced column name (non-null). |

- `NULL` input or a plan with no qualifying `ColumnReference` nodes returns zero rows.
- Attribute values are extracted into `nvarchar(200)` and then stripped of all `[` and `]` characters, so long escaped identifiers or names containing literal brackets can be truncated or altered. Explicit empty strings are retained.
- No catalog reads or side effects.

## Transactions, permissions, and limits

- Treat output as plan inspection rather than a complete dependency inventory.
- A table referenced only as an object in the plan (for example, in some `count(*)` plans) can be absent because no column attribute is emitted.
- Results can include access-path columns or underlying view/synonym targets, while query optimization can eliminate other references.

## Example

```sql
select	ServerName, DatabaseName, SchemaName, ObjectName, ColumnName
from z.fn_GetColumnReferencesFromQueryPlan(@QueryPlanXml);
```

## Dependencies

None. Pure XQuery inline table-valued function.
