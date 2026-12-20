# z.usp_CopyTableSchema

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_CopyTableSchema.sql)

## Purpose and behavior

Creates an empty table from an existing table's column, table-option, index, and default-constraint definitions—either within the same database (for example, preparing a staging table for `ALTER TABLE ... SWITCH PARTITION`) or across databases on the same SQL Server instance. It copies definitions, not rows, and does not perform partition switching.

Use `@ShowPlan = 1` to preview the ordered DDL statements (`Ordinal`, `PartName`, `Definition`) without modifying the target, or `@ShowPlan = 2` to capture the plan exclusively in `@PlanJson`.

When copying **within the same database**, index, key, and default names are generated using Schema Z naming conventions via [z.fn_GetExpectedName](z.fn_GetExpectedName.md) (with numeric suffixes on collisions and default constraints). When copying **across databases** (`@TargetDatabaseName` differs from `@DatabaseName`), original source index, key, and default constraint names are preserved verbatim.

What is copied:

- Column definitions (quoted identifiers preserving reserved words, spaces, Unicode, and embedded closing brackets; schema-qualified user types; XML schema collections; collations; computed expressions and `PERSISTED`/`NOT NULL`; `ROWGUIDCOL`; and original `IDENTITY` seed, increment, and `NOT FOR REPLICATION` when `@CopyIdentity = 1`). Copying identity metadata does not reseed an empty target to the source's current identity value; use [z.usp_CopyTableIdentity](z.usp_CopyTableIdentity.md) when needed.
- Table options (`lock_escalation`, `large value types out of row`, `text in row`).
- Supported indexes (primary keys, unique constraints, clustered/nonclustered rowstore indexes, clustered/nonclustered columnstore indexes, and primary/secondary XML indexes), including `optimize_for_sequential_key` (SQL Server 2019+).
- Table `DEFAULT` constraints.

Foreign keys, `CHECK` constraints, triggers, permissions, and extended properties are excluded; use the dedicated cross-database copy procedures ([z.usp_CopyForeignKey](z.usp_CopyForeignKey.md), [z.usp_CopyCheckConstraint](z.usp_CopyCheckConstraint.md), [z.usp_CopySqlModule](z.usp_CopySqlModule.md), [z.usp_CopyExtendedProperty](z.usp_CopyExtendedProperty.md)) when copying full schemas.

The former `z.fn_BuildQueryCopyTableSchema` is retired by System deployment; replace script-generation calls with `z.usp_CopyTableSchema` and `@ShowPlan = 1`.

## Parameters and defaults

```text
@FullSourceTableName nvarchar(520)
@FullTargetTableName nvarchar(520)
@FileGroupOrPartitionScheme nvarchar(600) = null
@DropTargetTableIfExists bit = 0
@CopyIdentity bit = 1
@CopyTableSchema bit = 1
@CopyIndexes bit = 1
@CopyXMLIndexes bit = 1
@CopyDefault bit = 1
@ScriptAfterTableCreation nvarchar(max) = null
@DataCompression varchar(20) = null
@PrintCode bit = 0
@PartitionNumber int = 1
@ShowPlan tinyint = 0
@DatabaseName nvarchar(max) = null
@TargetDatabaseName nvarchar(max) = null
@PlanJson nvarchar(max) = null output
```

- `@FullSourceTableName`: One- or two-part name of an existing visible user table in the source database (3- and 4-part names are rejected).
- `@FullTargetTableName`: Required two-part `<schema>.<table>` name in the target database (must differ from source when copying within the same database).
- `@FileGroupOrPartitionScheme`: Storage placement mode (spaces ignored for keyword matching):
  - `null` or `'UseSourceObjectFileGroup'`: Inherits each heap/index's filegroup separately (for a partitioned source, uses the destination filegroup mapped to `@PartitionNumber`, including empty partitions).
  - `'UseDefaultDatabaseFileGroup'`: Places the table and indexes on the target database's default filegroup.
  - `'UseSourceObjectPartitionScheme'`: Copies the source table's partition scheme and partitioning column (errors if the source is not partitioned).
  - `'MapByNameWithDefault'`: Maps the source default filegroup to the target default filegroup, validates and maps non-default `ROWS` filegroups by exact name in the target database (failing if any is missing or read-only), and preserves partition schemes and per-partition compression clauses.
  - `<FileGroupName>` or `<PartitionScheme>(<Column>)`: Explicit target filegroup or partition scheme override. A partition-scheme override creates a partitioned target; overrides differing from the source partition's storage can prevent `ALTER TABLE ... SWITCH`.
- `@DropTargetTableIfExists`: Set to `1` only when an existing target user table may be dropped and replaced (`@CopyTableSchema = 1` required). Default `0` protects existing targets.
- `@CopyIdentity`, `@CopyTableSchema`, `@CopyIndexes`, `@CopyXMLIndexes`, `@CopyDefault`: Select which DDL categories to emit/execute (all default to `1`). Setting `@CopyTableSchema = 0` requires an existing target table (in same-database mode or execution mode).
- `@ScriptAfterTableCreation`: Optional trusted SQL batch executed immediately after table creation and before table options, indexes, and defaults (`Ordinal = 10001`).
- `@DataCompression`: Optional override (`'NONE'`, `'ROW'`, `'PAGE'`, `'COLUMNSTORE'`, `'COLUMNSTORE_ARCHIVE'`). When `null`, inherits each selected heap/index partition's compression; when `@FileGroupOrPartitionScheme` is `'MapByNameWithDefault'` or targets a partition scheme whose `fanout` matches the partitioned source (including `'UseSourceObjectPartitionScheme'`), preserves per-partition compression (`ON PARTITIONS (...)`) across all partitions. Validation checks every source index type even if its copy flag is `0`; XML indexes accept only `'NONE'` even when `@CopyXMLIndexes = 0`.
- `@PrintCode`: When `1`, prints each generated SQL statement via [z.usp_PrintString](z.usp_PrintString.md) while executing it. Ignored when `@ShowPlan in (1, 2)`.
- `@PartitionNumber`: Source partition number whose placement and compression are inherited (`null` defaults to `1`; nonpartitioned sources accept only `1`).
- `@ShowPlan`, `@PlanJson`: `0` = execute; `1` = return `(Ordinal, PartName, Definition)` ordered by `Ordinal, PartName` and populate `@PlanJson` (JSON array, `'[]'` when empty); `2` = populate `@PlanJson` only with zero result sets.
- `@DatabaseName`, `@TargetDatabaseName`: Source database and optional target database on the local instance (resolved via [z.fn_ResolveDatabaseName](z.fn_ResolveDatabaseName.md)). `@DatabaseName = null` defaults to the current database; `@TargetDatabaseName = null` defaults to `@DatabaseName`.

## Results and side effects

- `@ShowPlan = 0`: No result set. Creates (or replaces when `@DropTargetTableIfExists = 1`) the empty target table and selected objects in `@TargetDatabaseName`. Prints statements when `@PrintCode = 1`.
- `@ShowPlan = 1`: Returns `Ordinal int`, `PartName varchar(30)` (`'Drop Table'`, `'Table'`, `'After Table'`, `'Table Options'`, `'Primary Key'`, `'Unique Key'`, `'Unique Index'`, `'Index'`, `'Column Store'`, `'Primary XML'`, `'Other XML'`, `'Default'`), `Definition nvarchar(max)`, and populates `@PlanJson`. Preview allows an existing target (and includes `'Drop Table'` at `Ordinal = 0` when `@DropTargetTableIfExists = 1`) without making changes, running `@ScriptAfterTableCreation`, printing, or opening a transaction.
- `@ShowPlan = 2`: No result set; populates `@PlanJson`.

Throws error `50000` for invalid `@ShowPlan` or unresolved databases, and error `50001` for invalid names, missing partitions, unsupported source features, missing/read-only target filegroups, incompatible compression overrides, or target existence violations.

## Transactions, permissions, and limits

Temporarily sets `implicit_transactions off` (restored by SQL Server on procedure return) and `nocount on`. Execution mode sets `xact_abort on` and wraps DDL in an explicit transaction: it commits only a transaction it started, or uses a savepoint inside a caller transaction. On a committable failure, rolls back its own transaction or savepoint before rethrowing; an uncommittable caller transaction (`xact_state() = -1`) must be rolled back by the caller.

Permissions must cover source catalog metadata, target schema/table/index DDL, and any SQL passed in `@ScriptAfterTableCreation` (which must be trusted). Concurrent DDL on the source table is not serialized.

Unsupported source constructs are rejected before any target changes:

- Memory-optimized, temporal, graph (node/edge), FileTable, and FILESTREAM tables.
- Sparse, column-set, generated-always, hidden, encrypted, masked, FILESTREAM, rule-bound, legacy `ANSI_PADDING OFF` (`char`/`varchar`/`binary`/`varbinary`), and standalone bound-default columns.
- Full-text, spatial, hash, JSON, selective XML, disabled, hypothetical, ordered columnstore, and data-clustered columnstore indexes, as well as enabled XML compression (SQL Server 2022/2025 checks guarded via `col_length`).
- Nonaligned partitioning (including a nonpartitioned base table with partitioned secondary indexes) when not using `'MapByNameWithDefault'`.

Supported copy metadata does not guarantee `ALTER TABLE ... SWITCH` eligibility; source constraints, indexed views, and other engine rules still apply. See [Architecture and operational limits](../architecture.md#operational-limits-and-troubleshooting).

## Example

```sql
-- Prepare an empty staging table matching partition 2 for SWITCH OUT
exec z.usp_CopyTableSchema
	@FullSourceTableName = N'dbo.Source',
	@FullTargetTableName = N'dbo.SourceArchive',
	@PartitionNumber = 2;

alter table dbo.Source switch partition 2 to dbo.SourceArchive;
```

## Dependencies

[z.fn_ResolveDatabaseName](z.fn_ResolveDatabaseName.md), [z.fn_GetExpectedName](z.fn_GetExpectedName.md), [z.usp_PrintString](z.usp_PrintString.md).
