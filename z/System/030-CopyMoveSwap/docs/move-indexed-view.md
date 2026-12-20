# Move or Rebuild Indexed Views (`z.usp_MoveIndexedView`)

[CopyMoveSwap](readme.md) | [System documentation](../../docs/readme.md)

Use `z.usp_MoveIndexedView` to relocate an existing indexed view's unique clustered index and nonclustered indexes to another filegroup or partition scheme, or to change their data compression in place, without dropping the view or losing view permissions and extended properties.

## Quick Start

```sql
-- 1. Preview statements targeting AppDB without modifying storage
exec z.usp_MoveIndexedView
	@ViewName = N'dbo.v_CustomerOrderTotals',
	@FileGroupOrPartitionScheme = N'FG_New',
	@DataCompression = 'PAGE',
	@DatabaseName = N'AppDB',
	@ShowPlan = 1;

-- 2. Execute the move online (Enterprise/Developer edition, outside an explicit transaction)
exec z.usp_MoveIndexedView
	@ViewName = N'dbo.v_CustomerOrderTotals',
	@FileGroupOrPartitionScheme = N'FG_New',
	@DataCompression = 'PAGE',
	@Online = 1,
	@DatabaseName = N'AppDB';

-- 3. Move onto a partition scheme (partition column must be part of the unique clustered key)
exec z.usp_MoveIndexedView
	@ViewName = N'dbo.v_CustomerOrderTotals',
	@FileGroupOrPartitionScheme = N'PS_OrderDate(OrderDate)',
	@DatabaseName = N'AppDB';

-- 4. Rebuild in place to change compression while keeping current storage placement
exec z.usp_MoveIndexedView
	@ViewName = N'dbo.v_CustomerOrderTotals',
	@DataCompression = 'ROW',
	@DatabaseName = N'AppDB';
```

## `z.usp_MoveIndexedView`

Source: [z.usp_MoveIndexedView.sql](../modules/1070%20Procedures/z.usp_MoveIndexedView.sql)

### Parameters

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@ViewName` | `nvarchar(max)` | *(required)* | Existing non-system indexed view in `@DatabaseName` (one- or two-part name). |
| `@FileGroupOrPartitionScheme` | `nvarchar(600)` | `null` | Target storage placement for the clustered and nonclustered indexes: `null` keeps each index's current filegroup or partition scheme; `'UseDefaultDatabaseFileGroup'` moves all indexes to the database's `DEFAULT` filegroup; `<FileGroupName>` moves all indexes to an existing writable `ROWS` filegroup; `<PartitionSchemeName>(<ColumnName>)` moves all indexes onto an existing writable `ROWS` partition scheme. |
| `@DataCompression` | `varchar(20)` | `null` | Optional compression override (`NONE`, `ROW`, or `PAGE`). When `null`, preserves existing compression (including per-partition compression when targeting a partition scheme with matching partition-function fanout). |
| `@Online` | `bit` | `0` | When `1`, adds `ONLINE = ON` to enabled index rebuild statements (requires SQL Server Enterprise/Developer edition and `@@trancount = 0`). Disabled nonclustered indexes are moved offline and immediately re-disabled. |
| `@DatabaseName` | `nvarchar(max)` | `null` | Target database on the same SQL Server instance (`null` defaults to the current database). |
| `@ShowPlan` | `tinyint` | `0` | `0` = execute; `1` = return ordered `(Ordinal, PartName, Definition)` rows and populate `@PlanJson`; `2` = populate `@PlanJson` only with zero result sets. |
| `@PlanJson` | `nvarchar(max)` `output` | `null` | JSON array of planned statements when `@ShowPlan in (1, 2)`. |

### Behavior

1. Validates that `@ViewName` resolves to a non-system indexed view (`index_id = 1`) whose unique clustered index is enabled, and validates `@FileGroupOrPartitionScheme` and `@DataCompression` before executing any DDL.
2. Rebuilds the unique clustered index first using `CREATE UNIQUE CLUSTERED INDEX ... WITH (DROP_EXISTING = ON, ...)`, followed by each nonclustered index in `index_id` order, executing every statement with the seven `SET` options required for indexed views (`ANSI_NULLS`, `QUOTED_IDENTIFIER`, `ANSI_PADDING`, `ANSI_WARNINGS`, `ARITHABORT`, `CONCAT_NULL_YIELDS_NULL` `ON`, `NUMERIC_ROUNDABORT` `OFF`).
3. Preserves index names, key columns and sort directions, `INCLUDE` columns, `PAD_INDEX`, `FILLFACTOR`, `ALLOW_ROW_LOCKS`, `ALLOW_PAGE_LOCKS`, `OPTIMIZE_FOR_SEQUENTIAL_KEY`, `STATISTICS_NORECOMPUTE`, `STATISTICS_INCREMENTAL` (when target placement is partitioned), and per-partition compression (when `@DataCompression` is `null` and the target partition scheme has the same partition-function `fanout` as the source). When moving a partitioned indexed view to a single filegroup or a different-fanout scheme with `@DataCompression = null`, partition 1's compression is applied.
4. Moves disabled nonclustered indexes onto the target placement with `DROP_EXISTING = ON` and immediately re-disables them (`ALTER INDEX ... DISABLE`) so the source filegroup has no remaining metadata references while disabled state is preserved.

## Prerequisites & Limitations

- Requires SQL Server 2019 (15.x) or later.
- **Disabled clustered index**: An indexed view whose unique clustered index is disabled is rejected upfront (`50000`).
- **Partitioning unique indexes**: When moving onto `<PartitionSchemeName>(<ColumnName>)`, `<ColumnName>` must exist on the view and be part of the key of the unique clustered index and every unique nonclustered index on the view (SQL Server requirement).
- **Transactions and `@Online = 1`**: `z.usp_MoveIndexedView` has no internal transaction control; run outside an explicit or implicit transaction (`@@trancount = 0`, `IMPLICIT_TRANSACTIONS OFF`) for large index rebuilds and whenever `@Online = 1` (`@Online = 1` rejects active and implicit caller transactions).
- **Permissions**: Callers need `ALTER` on the view and `VIEW DEFINITION` on the target database's filegroups and partition schemes.
