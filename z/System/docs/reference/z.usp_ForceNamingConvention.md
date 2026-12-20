# z.usp_ForceNamingConvention

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_ForceNamingConvention.sql)

## Purpose and behavior

Renames indexes, primary keys, unique constraints, default constraints, and foreign keys on selected tables and views in the current database to match Schema Z's naming conventions. Table and schema names stay unchanged. Preview the proposed renames with `@ShowPlan = 1` before applying them.

Expected names are sourced from [z.v_Indexes](z.v_Indexes.md), [z.v_DefaultConstraints](z.v_DefaultConstraints.md), and [z.v_ForeignKeys](z.v_ForeignKeys.md). Select target objects with one or more of:

- `@TableName`: Legacy single table or view name in the current database (positional calls remain supported).
- `@SchemaNames`: JSON array of schema names in the current database (selects all non-Microsoft-shipped user tables and views in those schemas). An existing empty schema is valid.
- `@TableNames`: JSON array of strictly two-part (`schema.object`) table or view names in the current database (delimited names containing dots or escaped brackets are supported).

Multiple selectors are combined and duplicate objects are processed once. Indexed views can contribute index rename candidates; ordinary views typically contribute none.

All selector validation completes before any rename runs. At least one selector must supply a schema or table/view. Malformed JSON arrays, non-string or blank array entries, overly long identifiers, non-two-part entries in `@TableNames`, or unknown schemas/objects throw error `50001`.

See [usage and migration examples](../usage.md#preview-and-enforce-naming-conventions).

## Parameters and defaults

```text
@TableName nvarchar(256) = null
@IgnoreError bit = 0
@SchemaNames nvarchar(max) = null
@TableNames nvarchar(max) = null
@ShowPlan bit = 0
```

- `@TableName`: Optional single table or view name in the current database (must not reference another database or server).
- `@IgnoreError`: Controls failure handling during execution. `0` (default) rethrows on the first failed `sys.sp_rename`; `1` prints `error_message()` and continues with remaining renames. Validation errors (`50001`) always stop the call regardless of `@IgnoreError`.
- `@SchemaNames`: Optional JSON array of schema-name strings in the current database (for example, `N'["dbo","sales"]'`).
- `@TableNames`: Optional JSON array of two-part schema-qualified table or view names in the current database (for example, `N'["dbo.Orders","sales.OrderLines"]'`).
- `@ShowPlan`: When `1`, returns the planned rename set without executing any `sys.sp_rename` calls. Defaults to `0`.

## Results and side effects

- **Preview mode (`@ShowPlan = 1`)**: Returns a result set ordered by `(ObjectName, ObjectType, NewName)` with columns:
  - `ObjectName` (`nvarchar(1200)`): Current qualified name passed to `sys.sp_rename` (`[schema].[constraint]` for primary keys, unique constraints, default constraints, and foreign keys; `[schema].[table].[index]` for other indexes).
  - `NewName` (`nvarchar(128)`): Expected target name.
  - `ObjectType` (`varchar(13)`): `'Object'` for constraints or `'Index'` for non-constraint indexes.
- **Execution mode (`@ShowPlan = 0`)**: No result set. Prints `Renaming <ObjectName> --> <NewName>` and invokes `sys.sp_rename` for each planned item in `(ObjectName, ObjectType, NewName)` order.

## Transactions, permissions, and limits

- **Transactions**: Sets `nocount on` and `xact_abort off`. Renames are not wrapped in an internal transaction, so earlier renames remain committed if a later rename fails (unless the caller wraps the call in its own transaction). The procedure does not roll back caller transactions.
- **Permissions**: Metadata visibility and `ALTER` permission on the target tables, views, and schemas determine what can be discovered and renamed.

## Example

```sql
-- Preview proposed renames for two schemas
exec z.usp_ForceNamingConvention
	@SchemaNames = N'["dbo","sales"]',
	@ShowPlan = 1;

-- Apply renames for specific tables, stopping on the first error
exec z.usp_ForceNamingConvention
	@TableNames = N'["dbo.Orders","sales.OrderLines"]',
	@IgnoreError = 0,
	@ShowPlan = 0;
```

## Dependencies

[z.v_Indexes](z.v_Indexes.md), [z.v_DefaultConstraints](z.v_DefaultConstraints.md), [z.v_ForeignKeys](z.v_ForeignKeys.md), `sys.objects`, `sys.sp_rename`, `openjson`, `isjson`.
