# z.SyncSubscriptionInitializationScript

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../baseline/2020%20Tables/z.SyncSubscriptionInitializationScript.sql) | [Foreign keys](../../baseline/2030%20Foreign%20Keys/z.SyncSubscriptionInitializationScript.sql)

## Purpose and behavior

Stores ordered, idempotent target DDL scripts for a [z.SyncConfig](z.SyncConfig.md) within a [z.SyncPublication](z.SyncPublication.md). [z.usp_SyncGenerateConfig](z.usp_SyncGenerateConfig.md) populates and refreshes these rows from [z.usp_SyncGenerateScripts](z.usp_SyncGenerateScripts.md) (schema creation, additive table creation/alteration, interface view, and `INSTEAD OF INSERT` trigger), and [z.usp_SyncDeployTarget](z.usp_SyncDeployTarget.md) executes them in `ScriptOrder` order on the target database.

Installation creates the table when absent and seeds no rows.

## Columns and defaults

| Column | Type | Required | Default and meaning |
| --- | --- | --- | --- |
| PublicationID | int | Yes | Owning publication in `z.SyncPublication`; leading primary key column |
| ConfigID | int | Yes | Owning config in `z.SyncConfig`; second primary key column, also indexed independently |
| ScriptOrder | int | Yes | Execution sequence number within `(PublicationID, ConfigID)` |
| Script | nvarchar(max) | Yes | T-SQL DDL batch executed on the target database |

## Constraints and operational limits

- **Primary key and index**:
  - `PK_z_SyncSubscriptionInitializationScript` clustered on `(PublicationID, ConfigID, ScriptOrder)`.
  - `IX_z_SyncSubscriptionInitializationScript_ConfigID` nonclustered on `(ConfigID)`.
- **Foreign keys**:
  - `FK_z_SyncSubscriptionInitializationScript_SyncPublication_PublicationID` references `z.SyncPublication(PublicationID)`.
  - `FK_z_SyncSubscriptionInitializationScript_SyncConfig_ConfigID` references `z.SyncConfig(ConfigID)`.

Scripts stored here are executed dynamically on the target database by `z.usp_SyncDeployTarget` (and automatically on first run or when requested by `z.usp_SyncOne`). Generated scripts are additive—they create missing schemas, tables, columns, and views/triggers without dropping existing target tables—so custom scripts added manually should likewise be safe to re-run.
