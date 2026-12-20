# Schema copy

[Object index](readme.md)

Use `z.usp_CopyTableSchema` to create an empty table with the columns, supported indexes and defaults of an existing table. It is useful when preparing a destination for a partition switch or recreating a table structure. It copies definitions, not data. Preview with `@ShowPlan = 1` before applying the generated statements.

## Interfaces

`z.usp_CopyTableSchema` generates and executes the schema-copy statements. With `@ShowPlan = 1`, it instead returns `Ordinal int`, `PartName varchar(30)` and `Definition nvarchar(max)` rows in execution order without executing generated SQL. [Procedure declaration](procedures.md#zusp_copytableschema).

## Inputs

Supply `@FullSourceTableName` and `@FullTargetTableName` as one- or two-part names (`@FullTargetTableName` requires a two-part `<schema>.<table>` name) inside the target database selected by `@DatabaseName` (for example `dbo.Source` and `dbo.Archive`). The [declaration](procedures.md#zusp_copytableschema) lists exact types and defaults.

| Parameter or group | How to use it |
| --- | --- |
| `@DatabaseName`, `@TargetDatabaseName` | `@DatabaseName` selects the source database (and target database when `@TargetDatabaseName` is `null`). Supply `@TargetDatabaseName` to copy a table definition across databases on the same SQL Server instance while preserving source index, key, and default names. Only `null` defaults to the current database. |
| `@PartitionNumber` | Select the source partition whose placement and compression should be copied. Omitted or NULL means partition 1; a nonpartitioned source accepts only 1. |
| `@ShowPlan`, `@PlanJson` | `@ShowPlan` accepts `0` (execute), `1` (return ordered script rows and populate `@PlanJson`), or `2` (populate `@PlanJson` with zero result sets). |
| `@DropTargetTableIfExists` | Set to 1 only when the existing target may be dropped and replaced. The default protects it. |
| `@CopyIdentity`, `@CopyTableSchema`, `@CopyIndexes`, `@CopyXMLIndexes`, `@CopyDefault` | Choose which definitions to copy. All default to 1. Disabling table creation requires an existing target. |
| `@FileGroupOrPartitionScheme`, `@DataCompression` | Leave NULL to inherit the selected source storage and compression, supply an explicit filegroup or `PartitionScheme(Column)`, or pass `'MapByNameWithDefault'` (maps source `DEFAULT` filegroup to target `DEFAULT`, non-default `ROWS` filegroups by exact name, and preserves partition schemes and per-partition compression). |
| `@ScriptAfterTableCreation` | Optional trusted SQL to run after creating the table, before indexes and defaults. |
| `@PrintCode` | Print generated SQL while executing it. Use `@ShowPlan` for a preview that makes no changes. |

Storage null inherits each heap/index filegroup separately. For a partitioned source, the filegroup is the destination mapped to that index's selected partition. Compression null similarly inherits each selected heap/index partition's compression, including NONE, ROW, PAGE, COLUMNSTORE and COLUMNSTORE_ARCHIVE where applicable. When `@DataCompression` is null and `@FileGroupOrPartitionScheme` targets a partition scheme whose partition function has the same `fanout` as the partitioned source (including `UseSourceObjectPartitionScheme`), per-partition compression clauses (`ON PARTITIONS (...)`) are preserved across all partitions of each heap, rowstore, and columnstore index instead of copying only `@PartitionNumber`. Empty partitions do not need allocated pages for storage resolution.

An explicit `@FileGroupOrPartitionScheme` overrides placement; an explicit `@DataCompression` overrides compression. A partition-scheme override creates a partitioned target, an exception to the normal nonpartitioned target. Overrides can prevent partition switching when they differ from the source partition's storage or compression. Validation checks every source index type before applying copy flags, including categories excluded from execution. A compression override must be supported by all of them; XML indexes accept only NONE even when XML copying is disabled.

For partition switch-out, leave both overrides null and pass the partition being switched:

```sql
exec z.usp_CopyTableSchema
	@FullSourceTableName = N'dbo.Source',
	@FullTargetTableName = N'dbo.SourceArchive',
	@PartitionNumber = 2;
alter table dbo.Source switch partition 2 to dbo.SourceArchive;
```

The former `z.fn_BuildQueryCopyTableSchema` is retired by System deployment. Replace script-generation calls with this procedure and `@ShowPlan = 1`. `@ShowPlan` and `@DatabaseName` are appended after `@PartitionNumber`; existing earlier parameters retain their positions. Replacement requires an explicit `@DropTargetTableIfExists = 1`.

## Effects, permissions and transactions

In execution mode, the procedure creates an empty table; it copies definitions, not rows, and does not perform the switch. Existing targets are rejected unless replacement is explicitly requested. Source metadata, overrides and target conditions are validated with direct errors before replacement.

Preview mode permits an existing target when reviewing a new table definition. Copy flags filter the returned statements exactly as they do for execution. When replacement is requested and a target exists, the preview includes its DROP statement first. Preview does not drop/create targets, run after-table SQL, invoke the printer, or begin/save/commit a transaction. `@ShowPlan = 1` takes precedence over `@PrintCode`. Invalid source metadata or overrides still raise errors. `@CopyTableSchema = 0` still requires an existing target.

The procedure temporarily disables implicit transactions while generating scripts and restores the caller's setting on return. DDL uses an explicit transaction. The procedure commits only a transaction it started; inside an existing transaction it uses a savepoint. A committable failure rolls back its own work. An uncommittable caller transaction must be rolled back by the caller. Printing generated code still executes it.

Permissions must cover source metadata, schema/table/index DDL and caller-provided SQL. SQL fragments must be trusted. Concurrent source DDL is not serialized.

## Dependencies and limitations

Column identifiers are quoted, preserving reserved keywords, spaces, Unicode and embedded closing brackets. For example, a column named `order` is scripted as `[order]`, and `A]B` as `[A]]B]`. Index keys/includes, XML fields, partition keys and default-column references use the same quoting; computed and filter expressions retain their stored SQL definitions.

Copies columns, supported indexes and defaults with target-based names. Column metadata includes original identity seed/increment when enabled, collation, schema-qualified types and computed expressions/persistence. Copying identity metadata does not reseed an empty target to the source's current identity value. Foreign keys, CHECK constraints, triggers, permissions and extended properties are excluded.

The table, ordinary/columnstore indexes, XML indexes and defaults flags select distinct script categories. After-table SQL runs immediately after table creation and before index/default definitions. Supported SQL Server versions start at 2019 (15.x); sequential-key options are emitted for ordinary rowstore indexes and key constraints.

Unsupported sources are rejected before target changes: memory-optimized, temporal, graph and FILESTREAM tables; sparse, generated, hidden, encrypted or masked columns; full-text, spatial/hash/JSON, selective XML, ordered/data-clustered columnstore indexes and enabled XML compression; legacy ANSI_PADDING OFF columns and standalone bound defaults. Disabled/hypothetical indexes and nonaligned partitioning, including an ordinary base table with partitioned secondary indexes, are also rejected. Supported copy metadata is not a guarantee that every source can be switched: source constraints, indexed views and other engine restrictions can still prevent a switch. Check the engine's SWITCH requirements and test the intended operation.

## Cross-database metadata copy primitives

The `/System` subsystem also provides fine-grained, script-first procedures for copying database-level metadata across databases on the same SQL Server instance. All share the same preview and error-handling contract:

- `@SourceDatabaseName nvarchar(max) = null` (defaults to current database) and `@TargetDatabaseName nvarchar(max) = null` (required when `@ShowPlan = 0`; optional standalone scripting when `@ShowPlan in (1, 2)`).
- `@ShowPlan tinyint = 0` (`0` = execute, `1` = return `(Ordinal, PartName, Definition)` and populate `@PlanJson`, `2` = populate `@PlanJson` only with zero result sets) and `@PlanJson nvarchar(max) = null output`.
- `@ContinueOnError bit = 1` (catches per-statement execution errors and prints warnings when `1`; rethrows immediately when `0` or when an outer transaction is uncommittable).
- `@ExcludeSchemaZ bit = null` (auto-skips schema `z` when Schema Z is installed in `@SourceDatabaseName` and no explicit `@SchemaName` filter is supplied).
- Objects that error on re-creation emit idempotent existence checks (`if ... is null` / `if not exists (...)`); naturally idempotent statements (`DBCC CHECKIDENT`) emit clean unguarded SQL.

| Procedure | Purpose | Source |
| --- | --- | --- |
| `z.usp_CopySchema` | Creates missing user schemas (`schema_id > 4 and < 16384`). | [SQL](../../modules/1070%20Procedures/z.usp_CopySchema.sql) |
| `z.usp_CopyUserType` | Copies alias data types and user-defined table types (columns, inline defaults, PK/UQ, inline indexes, checks). Skips CLR and memory-optimized types with a message. | [SQL](../../modules/1070%20Procedures/z.usp_CopyUserType.sql) |
| `z.usp_CopyXmlSchemaCollection` | Copies user XML schema collections (`xml_collection_id > 1`). | [SQL](../../modules/1070%20Procedures/z.usp_CopyXmlSchemaCollection.sql) |
| `z.usp_CopySequence` | Creates missing sequences and optionally synchronizes current values via `ALTER SEQUENCE ... RESTART WITH` (`@SyncCurrentValue = 1`, exact match — re-running with `@SyncCurrentValue = 1` resets Target to Source's value; pass `0` to leave existing values untouched), preserving exhausted non-cycling sequences by restarting at `current_value` and consuming one value. | [SQL](../../modules/1070%20Procedures/z.usp_CopySequence.sql) |
| `z.usp_CopySynonym` | Creates missing user synonyms preserving `base_object_name`. | [SQL](../../modules/1070%20Procedures/z.usp_CopySynonym.sql) |
| `z.usp_CopyDefaultConstraint` | Copies missing table `DEFAULT` constraints (checking both constraint name and column default absence). | [SQL](../../modules/1070%20Procedures/z.usp_CopyDefaultConstraint.sql) |
| `z.usp_CopyCheckConstraint` | Copies table `CHECK` constraints (`@WithCheck = 1`), preserving trusted, untrusted, disabled, and `NOT FOR REPLICATION` states. | [SQL](../../modules/1070%20Procedures/z.usp_CopyCheckConstraint.sql) |
| `z.usp_CopyForeignKey` | Copies table `FOREIGN KEY` constraints (`@WithCheck = 1`), preserving cascades, trusted, untrusted, disabled, and `NOT FOR REPLICATION` states. | [SQL](../../modules/1070%20Procedures/z.usp_CopyForeignKey.sql) |
| `z.usp_CopyTableIdentity` | Synchronizes table `IDENTITY` current values (advance-only, matching tables using Target's collation) using overflow-proof `decimal(38, 0)` calculations and clean `DBCC CHECKIDENT` statements. | [SQL](../../modules/1070%20Procedures/z.usp_CopyTableIdentity.sql) |
| `z.usp_CopyIndexedView` | Copies indexed views (schema-bound view definition, unique clustered index, nonclustered indexes, per-partition compression, and disabled index states) without creating underlying base tables. Supports `@SchemaName`, `@ViewName`, `@FileGroupOrPartitionScheme` (`MapByNameWithDefault`, `UseSourceObjectFileGroup`, `UseDefaultDatabaseFileGroup`, `<FG>`, or `<PS>(<Col>)`), and `@DataCompression` (`NONE`, `ROW`, `PAGE`). | [SQL](../../modules/1070%20Procedures/z.usp_CopyIndexedView.sql) |
| `z.usp_CopySqlModule` | Copies dependency-ordered views, functions, procedures, indexed views (delegated to `z.usp_CopyIndexedView` at their topological position when `@IncludeIndexedViews = 1` so `WITH (NOEXPAND)` callers compile), DML triggers (`ANSI_NULLS`/`QUOTED_IDENTIFIER`, disabled state, `sp_settriggerorder`), and database DDL triggers (`parent_class = 0`) without rewriting `sys.sql_modules.definition`. Filterable via `@ObjectTypes` (`V,FN,IF,TF,P,TR,DDL`), `@SchemaName`, `@ObjectName`, and `@IncludeIndexedViews`. | [SQL](../../modules/1070%20Procedures/z.usp_CopySqlModule.sql) |
| `z.usp_CopyExtendedProperty` | Copies non-system extended properties (excluding Service Broker classes when `@ExcludeServiceBroker = 1`, and optionally database-level DDL triggers when `@ExcludeDatabaseDdlTriggers = 1`) using `z.fn_FormatSqlVariantLiteral` and `sys.fn_listextendedproperty` existence checks. | [SQL](../../modules/1070%20Procedures/z.usp_CopyExtendedProperty.sql) |
