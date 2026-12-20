# z.usp_MoveIndexedView

[CopyMoveSwap](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_MoveIndexedView.sql)

## Purpose and behavior

Moves or rebuilds an existing indexed view's unique clustered index and nonclustered indexes to another filegroup or partition scheme (or changes their data compression in place) using `CREATE ... INDEX ... WITH (DROP_EXISTING = ON)`, without dropping the view or losing view permissions and extended properties.

Execution flow:

1. Validates `@ShowPlan`, `@Online` transaction rules, `@DataCompression`, `@ViewName`, `@DatabaseName`, and `@FileGroupOrPartitionScheme`.
2. Validates that `@ViewName` resolves to a non-system indexed view (`index_id = 1`) whose unique clustered index is enabled, and when targeting `<PartitionSchemeName>(<ColumnName>)`, validates that `<ColumnName>` exists on the view and is part of the unique clustered index key and every unique nonclustered index key.
3. Rebuilds the unique clustered index first using `CREATE UNIQUE CLUSTERED INDEX ... WITH (DROP_EXISTING = ON, ...)`, followed by each nonclustered index in `index_id` order, executing every statement with the seven `SET` options required for indexed views (`ANSI_NULLS`, `QUOTED_IDENTIFIER`, `ANSI_PADDING`, `ANSI_WARNINGS`, `ARITHABORT`, `CONCAT_NULL_YIELDS_NULL` `ON`, `NUMERIC_ROUNDABORT` `OFF`).
4. Preserves index names, key columns and sort directions, `INCLUDE` columns, `PAD_INDEX`, `FILLFACTOR`, `ALLOW_ROW_LOCKS`, `ALLOW_PAGE_LOCKS`, `OPTIMIZE_FOR_SEQUENTIAL_KEY`, `STATISTICS_NORECOMPUTE`, `STATISTICS_INCREMENTAL` (when target placement is partitioned), and per-partition compression (when `@DataCompression` is `null` and the target partition scheme has the same partition-function `fanout` as the source; otherwise partition 1's compression is applied).
5. Moves disabled nonclustered indexes onto the target placement offline with `DROP_EXISTING = ON` and immediately re-disables them (`ALTER INDEX ... DISABLE`) so the source filegroup has no remaining metadata references while disabled state is preserved.

## Parameters and defaults

```text
@ViewName nvarchar(max)
@FileGroupOrPartitionScheme nvarchar(600) = null
@DataCompression varchar(20) = null
@Online bit = 0
@DatabaseName nvarchar(max) = null
@ShowPlan tinyint = 0
@PlanJson nvarchar(max) = null output
```

- `@ViewName`: Required. Existing non-system indexed view in `@DatabaseName` (one- or two-part name).
- `@FileGroupOrPartitionScheme`: Target storage placement for the clustered and nonclustered indexes: `null` (default) keeps each index's current filegroup or partition scheme; `'UseDefaultDatabaseFileGroup'` moves all indexes to the database's `DEFAULT` filegroup; `<FileGroupName>` moves all indexes to an existing writable `ROWS` filegroup; `<PartitionSchemeName>(<ColumnName>)` moves all indexes onto an existing writable `ROWS` partition scheme.
- `@DataCompression`: Optional compression override (`NONE`, `ROW`, or `PAGE`). When `null` (default), preserves existing compression (including per-partition compression when targeting a partition scheme with matching partition-function fanout).
- `@Online`: When `1`, adds `ONLINE = ON` to enabled index rebuild statements (requires SQL Server Enterprise/Developer edition and `@@trancount = 0`). Disabled nonclustered indexes are moved offline and immediately re-disabled (`0` default).
- `@DatabaseName`: Target database on the same SQL Server instance (`null` defaults to the current database).
- `@ShowPlan`: `0` (default) = execute; `1` = return ordered `(Ordinal, PartName, Definition)` rows and populate `@PlanJson`; `2` = populate `@PlanJson` only with zero result sets.
- `@PlanJson`: Optional `OUTPUT`. JSON array of planned statements when `@ShowPlan in (1, 2)`.

## Results and side effects

- When `@ShowPlan = 0`: returns no result set and rebuilds/moves all indexes on the indexed view.
- When `@ShowPlan = 1`: returns one result set (`Ordinal`, `PartName`, `Definition`) and populates `@PlanJson` without modifying storage.
- When `@ShowPlan = 2`: returns no result set and populates `@PlanJson` without modifying storage.
- Throws error `50000` when `@ShowPlan` is not `0`, `1`, or `2`, when `@Online = 1` and `@ShowPlan = 0` inside an active or implicit transaction, when the view does not exist or its unique clustered index is disabled, or when `@FileGroupOrPartitionScheme` or `@DataCompression` fail validation.

## Transactions, permissions, and limits

- **Transaction ownership**: Sets `NOCOUNT, XACT_ABORT ON`. Has no internal transaction control; run outside an explicit or implicit transaction (`@@trancount = 0`, `IMPLICIT_TRANSACTIONS OFF`) for large index rebuilds and whenever `@Online = 1` (`@Online = 1` rejects active and implicit caller transactions).
- **Edition requirement**: `@Online = 1` requires SQL Server Enterprise or Developer edition.
- **Partitioning unique indexes**: When moving onto `<PartitionSchemeName>(<ColumnName>)`, `<ColumnName>` must exist on the view and be part of the key of the unique clustered index and every unique nonclustered index on the view (SQL Server requirement).
- **Permissions**: Callers need `ALTER` on the view and `VIEW DEFINITION` on the target database's filegroups and partition schemes.

## Example

```sql
-- Move an indexed view online to FG_New with PAGE compression
exec z.usp_MoveIndexedView
	@ViewName = N'dbo.v_CustomerOrderTotals',
	@FileGroupOrPartitionScheme = N'FG_New',
	@DataCompression = 'PAGE',
	@Online = 1,
	@DatabaseName = N'AppDB';
```

## Dependencies

`z.fn_ResolveDatabaseName`.
