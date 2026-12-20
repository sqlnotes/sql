# Framework reference

[System](../readme.md)

Choose an object below to find its purpose, parameters, results, side effects, and source link. Start with [Using System](../usage.md) for practical examples, and see [Architecture and limitations](../architecture.md) for deployment order, semaphore coordination, and operational limits. For deployment tables and installer interfaces, see the [Installer reference](../../../docs/reference.md).

Required parameters have no default in the declaration. Function callers generally use `default` in an argument position to select a declared default. Supporting constraints and indexes are documented with their table and source.

## Sequences and settings table

| Object | Responsibility |
| --- | --- |
| [z.SeqGeneralID](z.SeqGeneralID.md) | Supplies the 28-bit sequence component of Schema Z datetime-encoded `bigint` identifiers |
| [z.SeqInt](z.SeqInt.md) | Generates positive `int` identifiers in the current database |
| [z.Settings](z.Settings.md) | Stores database-local configuration settings as named Unicode text values |

## Catalog views

| Object | Responsibility |
| --- | --- |
| [z.v_Objects](z.v_Objects.md) | Exposes one row per column of every catalog object with formatted types, primary-key ordinals, identity, and computed-column metadata |
| [z.v_Indexes](z.v_Indexes.md) | Exposes nonheap indexes on user tables and views with expected names, key/included column fragments, filters, compression, and options |
| [z.v_PartitionedIndexes](z.v_PartitionedIndexes.md) | Exposes one row per partition of every partitioned heap or index with row counts, filegroups, boundaries, and compression |
| [z.v_ForeignKeys](z.v_ForeignKeys.md) | Exposes foreign keys with parent/referenced tables, quoted column lists, referential actions, status flags, and expected names |
| [z.v_CheckConstraints](z.v_CheckConstraints.md) | Exposes check-constraint definitions with parent table, parent column, and disabled, system-named, and trust flags |
| [z.v_DefaultConstraints](z.v_DefaultConstraints.md) | Exposes default-constraint definitions with parent table, parent column, system-named flag, and expected conventional names |

## String, date, ID, and formatting functions

| Object | Responsibility |
| --- | --- |
| [z.fn_ASCIILettersOnly](z.fn_ASCIILettersOnly.md) | Removes all characters except English ASCII letters (`A`–`Z`, `a`–`z`) from a `varchar(max)` string |
| [z.fn_DigitsOnly](z.fn_DigitsOnly.md) | Keeps only ASCII decimal digits (`0`–`9`) from a `varchar(max)` string |
| [z.fn_StandardizeFileName](z.fn_StandardizeFileName.md) | Sanitizes a string for safe use as a filename component across backup, restore, and cleanup routines |
| [z.fn_SplitLines](z.fn_SplitLines.md) | Splits multiline text into numbered rows on CR, LF, and CRLF line endings |
| [z.fn_SplitString](z.fn_SplitString.md) | Splits delimited text into numbered rows using a single- or multi-character separator while preserving trailing spaces |
| [z.fn_SplitStringFixedLength](z.fn_SplitStringFixedLength.md) | Breaks a string into sequential fixed-length character chunks while preserving trailing spaces |
| [z.fn_FormatDurationMilliseconds](z.fn_FormatDurationMilliseconds.md) | Formats a signed millisecond duration as `days hh:mm:ss.fff` without wrapping days at 24 hours |
| [z.fn_FormatDurationSeconds](z.fn_FormatDurationSeconds.md) | Formats a duration in seconds as a compact time string expanding to hours and days only when needed |
| [z.fn_FormatSqlVariantLiteral](z.fn_FormatSqlVariantLiteral.md) | Formats a `sql_variant` value into a lossless, type-preserving T-SQL literal expression |
| [z.fn_GenerateRandomDate](z.fn_GenerateRandomDate.md) | Maps a caller-supplied random fraction to a `datetime` value within a chosen range to whole-second precision |
| [z.fn_GetPeriodStart](z.fn_GetPeriodStart.md) | Calculates the start of the anchored time interval containing a given date |
| [z.fn_IntToBase36](z.fn_IntToBase36.md) | Encodes a nonnegative 32-bit integer in lowercase base 36 (variable or fixed 6-character length) |
| [z.fn_GenerateZSequenceID](z.fn_GenerateZSequenceID.md) | Combines elapsed seconds since `1900-01-01` and a 28-bit sequence number into a time-ordered `bigint` identifier |
| [z.fn_DecodeZSequenceID](z.fn_DecodeZSequenceID.md) | Splits a Schema Z `bigint` identifier into its embedded timestamp and 28-bit sequence number |
| [z.fn_ZSequenceIDToDatetime](z.fn_ZSequenceIDToDatetime.md) | Extracts the scalar timestamp component from a Schema Z `bigint` identifier |
| [z.fn_SqlVariantToBigint](z.fn_SqlVariantToBigint.md) | Safely converts numeric, character, or up-to-8-byte binary `sql_variant` values to `bigint` |
| [z.fn_SqlVariantToDateTime](z.fn_SqlVariantToDateTime.md) | Interprets a `sql_variant` value as a `datetime` and reports its original SQL Server base type |

## Environment, error, trigger-skip, settings, and query functions

| Object | Responsibility |
| --- | --- |
| [z.fn_IsAmazonRDS](z.fn_IsAmazonRDS.md) | Checks whether the current SQL Server instance matches the Amazon RDS heuristic |
| [z.fn_IsAzureDatabase](z.fn_IsAzureDatabase.md) | Identifies Azure SQL Database and Azure SQL Managed Instance via `EngineEdition` |
| [z.fn_IsHostedDatabase](z.fn_IsHostedDatabase.md) | Reports whether the instance is recognized as a managed hosted database (Azure or Amazon RDS) |
| [z.fn_IsLinux](z.fn_IsLinux.md) | Checks whether the SQL Server host operating system is Linux |
| [z.fn_ResolveDatabaseName](z.fn_ResolveDatabaseName.md) | Resolves a database name parameter to the canonical `sysname` of an existing, online, accessible local database |
| [z.fn_GetFullErrorMessage](z.fn_GetFullErrorMessage.md) | Formats the active `CATCH` error context as a human-readable message string |
| [z.fn_GetFullErrorJson](z.fn_GetFullErrorJson.md) | Formats the active `CATCH` error context as a single JSON object for structured logging |
| [z.fn_ShouldSkipTrigger](z.fn_ShouldSkipTrigger.md) | Checks whether the current session requested that a cooperating trigger skip execution |
| [z.fn_GetSetting](z.fn_GetSetting.md) | Reads a single database-local text setting from `z.Settings` by name |
| [z.fn_GetLastCommittedRowVersion](z.fn_GetLastCommittedRowVersion.md) | Returns an inclusive upper `rowversion` watermark (`min_active_rowversion() - 1`) for incremental polling |
| [z.fn_GetExpectedName](z.fn_GetExpectedName.md) | Builds the conventional object name Schema Z expects for an index or constraint |
| [z.fn_BuildQueryMergeTable](z.fn_BuildQueryMergeTable.md) | Builds a metadata-driven `MERGE` script template and component clauses for an existing table |
| [z.fn_GetColumnReferencesFromQueryPlan](z.fn_GetColumnReferencesFromQueryPlan.md) | Extracts distinct column references from a SQL Server execution-plan XML document |

## Coordination, settings, and trigger-skip procedures

| Object | Responsibility |
| --- | --- |
| [z.usp_AcquireSemaphore](z.usp_AcquireSemaphore.md) | Reserves one of `@TotalCount` capacity-limited slots using SQL Server application locks |
| [z.usp_ReleaseSemaphore](z.usp_ReleaseSemaphore.md) | Releases a semaphore slot previously acquired by `z.usp_AcquireSemaphore` in the current database |
| [z.usp_SkipTrigger](z.usp_SkipTrigger.md) | Sets or clears `SESSION_CONTEXT` flags requesting cooperating triggers to skip work on the current connection |
| [z.usp_SetSetting](z.usp_SetSetting.md) | Creates, updates, or removes a named text setting in `z.Settings` |

## Cross-database schema and metadata copy procedures

| Object | Responsibility |
| --- | --- |
| [z.usp_CopyTableSchema](z.usp_CopyTableSchema.md) | Creates an empty table from an existing table's columns, options, indexes, and default constraints (same-DB or cross-DB) |
| [z.usp_CopySchema](z.usp_CopySchema.md) | Scripts or copies user schemas from a source database to a target database on the same instance |
| [z.usp_CopyUserType](z.usp_CopyUserType.md) | Scripts or copies user-defined alias data types and table types between same-instance databases |
| [z.usp_CopyXmlSchemaCollection](z.usp_CopyXmlSchemaCollection.md) | Scripts or copies user XML schema collections between same-instance databases |
| [z.usp_CopySequence](z.usp_CopySequence.md) | Scripts or copies user sequence objects with optional current-value synchronization |
| [z.usp_CopySynonym](z.usp_CopySynonym.md) | Scripts or copies user synonyms preserving `base_object_name` verbatim |
| [z.usp_CopyDefaultConstraint](z.usp_CopyDefaultConstraint.md) | Scripts or copies table `DEFAULT` constraints using idempotent existence checks |
| [z.usp_CopyCheckConstraint](z.usp_CopyCheckConstraint.md) | Scripts or copies table `CHECK` constraints preserving trust, disabled, and replication states |
| [z.usp_CopyForeignKey](z.usp_CopyForeignKey.md) | Scripts or copies table `FOREIGN KEY` constraints preserving column order, referential actions, and trust states |
| [z.usp_CopySqlModule](z.usp_CopySqlModule.md) | Scripts or copies SQL modules without rewriting `sys.sql_modules.definition` |
| [z.usp_CopyIndexedView](z.usp_CopyIndexedView.md) | Scripts or copies indexed views (views with a non-hypothetical clustered index) between same-instance databases |
| [z.usp_CopyTableIdentity](z.usp_CopyTableIdentity.md) | Synchronizes table `IDENTITY` current values from a source database to matching target tables |
| [z.usp_CopyExtendedProperty](z.usp_CopyExtendedProperty.md) | Scripts or copies non-system extended properties using lossless `sql_variant` literals |

## Administrative, maintenance, and deployment procedures

| Object | Responsibility |
| --- | --- |
| [z.usp_CreateServiceJob_System](z.usp_CreateServiceJob_System.md) | Creates or reconciles Schema Z's recurring hourly general-maintenance SQL Agent job |
| [z.usp_DataInitializationHelper](z.usp_DataInitializationHelper.md) | Generates and prints a reusable `MERGE` initialization script from a table's current rows |
| [z.usp_DataInitializationMaster](z.usp_DataInitializationMaster.md) | Runs data-initialization procedures sequentially through `z.usp_ExecuteProcedures` |
| [z.usp_DropAllLocalTempTables](z.usp_DropAllLocalTempTables.md) | Removes local temporary tables (`#...`) visible to the call in the current session |
| [z.usp_DropObject](z.usp_DropObject.md) | Drops a supported database object in the current database by name |
| [z.usp_ExecuteProcedures](z.usp_ExecuteProcedures.md) | Runs groups of maintenance or initialization procedures across selected databases on the local instance |
| [z.usp_ForceNamingConvention](z.usp_ForceNamingConvention.md) | Renames indexes, primary keys, unique constraints, default constraints, and foreign keys to match Schema Z conventions |
| [z.usp_GeneralHourlyMaintenance](z.usp_GeneralHourlyMaintenance.md) | Runs all schema-`z` hourly general-maintenance procedures sequentially in the current database |
| [z.usp_GeneralHourlyMaintenance_System](z.usp_GeneralHourlyMaintenance_System.md) | Runs System's hourly maintenance tasks (Partition retention and out-of-row large values) |
| [z.usp_GetQueryResultToSQL](z.usp_GetQueryResultToSQL.md) | Converts a query's first result set into a standalone `SELECT ... FROM (VALUES ...)` SQL statement |
| [z.usp_PrintString](z.usp_PrintString.md) | Prints a long Unicode string (`nvarchar(max)`) without truncating at SQL Server's 4,000-character `PRINT` limit |
| [z.usp_RefeshAllSQLModules](z.usp_RefeshAllSQLModules.md) | Refreshes SQL Server's stored metadata for all visible, non-encrypted SQL modules in the current database |
| [z.usp_RemoveBlocker](z.usp_RemoveBlocker.md) | Starts a background SQL Agent job that terminates user sessions blocking the calling connection |
| [z.usp_RemoveSchemaZ](z.usp_RemoveSchemaZ.md) | Uninstalls Schema Z from the current database, including schema-`z` objects, generic partitions, and schema `z` |
| [z.usp_SetLargeValueOutOfRow](z.usp_SetLargeValueOutOfRow.md) | Enables SQL Server's `large value types out of row` table option for one or all eligible user tables |
| [z.usp_SuppressBackupSuccessMessages](z.usp_SuppressBackupSuccessMessages.md) | Enables global trace flag `3226` to suppress routine backup success entries in the error log |
