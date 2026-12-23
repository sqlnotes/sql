# Framework reference

[Sync](../readme.md)

Choose an object below to configure connections, publications, configs, lifecycle hooks, filters, target DDL generation, Change Tracking/CDC management, or progress inspection. Start with [usage and ETL patterns](../usage.md) for complete workflows, and see [architecture and limitations](../architecture.md) for topology diagrams, parameter contracts, and operational boundaries.

## Sequences

| Object | Responsibility |
| --- | --- |
| [z.SeqSyncConfig](z.SeqSyncConfig.md) | Allocates positive `int` identifiers for `z.SyncConfig.ConfigID` |
| [z.SeqSyncPublication](z.SeqSyncPublication.md) | Allocates positive `int` identifiers for `z.SyncPublication.PublicationID` |

## Tables

| Object | Responsibility |
| --- | --- |
| [z.SyncConnection](z.SyncConnection.md) | Reusable local, same-instance, and future remote connection endpoints |
| [z.SyncPublication](z.SyncPublication.md) | Groups configs sharing source/target endpoints, concurrency limits, interval, and source isolation level |
| [z.SyncFilter](z.SyncFilter.md) | Stored watermark and initialization filter scripts (`1`–`10` seeded by default) |
| [z.SyncConfig](z.SyncConfig.md) | Per-table or custom ETL config definitions, scripts, filter parameters, target object, batch size, and interleaved delta interval |
| [z.SyncConfigEvent](z.SyncConfigEvent.md) | Optional lifecycle hook scripts across `Controller`, `Source`, and `Target` sides |
| [z.SyncSubscriptionInitializationScript](z.SyncSubscriptionInitializationScript.md) | Ordered additive target DDL scripts retained for idempotent deployment and schema evolution |
| [z.SyncProgress](z.SyncProgress.md) | Current run status, saved watermarks (`Param3`–`Param6`), initialization flag, and error tracking |
| [z.SyncHistory](z.SyncHistory.md) | Partitioned run history for successful transfers delivering one or more rows |

## Functions, views, and triggers

| Object | Responsibility |
| --- | --- |
| [z.fn_SyncGetChangeDataCaptureInstanceName](z.fn_SyncGetChangeDataCaptureInstanceName.md) | Builds the `SchemaZSync_<Schema>_<Table>` capture instance name |
| [z.fn_SyncGetConfigName](z.fn_SyncGetConfigName.md) | Builds the standard `Pub<PublicationID>-<Schema>-<Table>` config name |
| [z.v_SyncProgress](z.v_SyncProgress.md) | Joined progress, config, publication, connection, filter, derived `Status`, effective `IsActive`, and throughput metrics |
| [z.v_SyncPublication](z.v_SyncPublication.md) | Publication metadata, endpoints, config counts, and real-time lock-based running status |
| [z.TRI_SyncProgress](z.TRI_SyncProgress.md) | Records successful non-empty runs in `z.SyncHistory` and updates `SyncHistoryID` |
| [z.TRI_v_SyncProgress](z.TRI_v_SyncProgress.md) | Routes `IsActive` updates to `z.SyncConfig` and deletes to `z.SyncProgress` |

## Configuration, execution, and progress procedures

| Object | Responsibility |
| --- | --- |
| [z.usp_CreateSyncPublisher](z.usp_CreateSyncPublisher.md) | Creates or retrieves a `z.SyncPublication` row |
| [z.usp_SyncRemovePublication](z.usp_SyncRemovePublication.md) | Removes a `z.SyncPublication` row and all of its child metadata (including `z.SyncHistory`) after verifying no sync is running |
| [z.usp_CreateSyncConfig](z.usp_CreateSyncConfig.md) | Upserts `z.SyncConfig`, reconciles up to 12 `z.SyncConfigEvent` scripts, and optionally clears progress |
| [z.usp_SyncOne](z.usp_SyncOne.md) | Runs a same-instance Sync config end-to-end with semaphore locking, filter evaluation, target deploy, copy (with optional interleaved deltas during initialization), and progress logging |
| [z.usp_SyncPublication](z.usp_SyncPublication.md) | Runs `z.usp_SyncOne` across all active configs in a same-instance publication using separate WorkerPool groups for initialization and incremental tasks |
| [z.usp_SyncCleanup](z.usp_SyncCleanup.md) | Cleans up leftover session semaphore locks, `SESSION_CONTEXT`, and `@@spid`-owned `Running` progress on an open connection after client cancellation |
| [z.usp_SyncEvaluateFilter](z.usp_SyncEvaluateFilter.md) | Runs a config's `z.SyncFilter.Script` on the same-instance source database and outputs updated parameters (supports `@EvaluateAsDelta = 1`) |
| [z.usp_SyncCopy](z.usp_SyncCopy.md) | Runs lifecycle hooks, sets `SESSION_CONTEXT`, validates source columns, and copies data in batches (with optional periodic interleaved deltas during initialization) or a single batch |
| [z.usp_UpdateSyncProgress](z.usp_UpdateSyncProgress.md) | Upserts `z.SyncProgress` for run start, batch counters, mid-run parameter checkpoints, completion watermarks, and errors |

## Schema, script generation, and target deployment procedures

| Object | Responsibility |
| --- | --- |
| [z.usp_SyncGetTableSchema](z.usp_SyncGetTableSchema.md) | Reads column and leading rowstore index metadata for a same-instance table |
| [z.usp_SyncGenerateScripts](z.usp_SyncGenerateScripts.md) | Generates four additive target DDL scripts (`@CreateSchema`, `@CreateTable`, `@CreateInterface`, `@CreateTrigger`) without executing them |
| [z.usp_SyncGenerateConfig](z.usp_SyncGenerateConfig.md) | Generates or updates a `z.SyncConfig` row and refreshes stored target DDL scripts |
| [z.usp_SyncDeployTarget](z.usp_SyncDeployTarget.md) | Executes stored `z.SyncSubscriptionInitializationScript` rows on the target database |

## Utility SQL execution procedures

| Object | Responsibility |
| --- | --- |
| [z.usp_SyncExecuteSQL](z.usp_SyncExecuteSQL.md) | Executes dynamic SQL in the current or a named same-instance database |
| [z.usp_SyncExecuteSQLWithOutput](z.usp_SyncExecuteSQLWithOutput.md) | Executes dynamic SQL in the current or a named same-instance database with up to two `nvarchar(max)` outputs |

## Change Tracking and CDC management procedures

| Object | Responsibility |
| --- | --- |
| [z.usp_SyncEnableChangeTrackingOnDB](z.usp_SyncEnableChangeTrackingOnDB.md) | Enables Change Tracking on a same-instance database |
| [z.usp_SyncEnableChangeTracking](z.usp_SyncEnableChangeTracking.md) | Enables Change Tracking on a database and table |
| [z.usp_SyncDisableChangeTracking](z.usp_SyncDisableChangeTracking.md) | Disables Change Tracking on a table |
| [z.usp_SyncDisableChangeTrackingOnDB](z.usp_SyncDisableChangeTrackingOnDB.md) | Disables Change Tracking on all tracked tables and the database |
| [z.usp_SyncEnableChangeDataCaptureOnDB](z.usp_SyncEnableChangeDataCaptureOnDB.md) | Enables CDC on a database (including Amazon RDS) and configures capture/cleanup jobs |
| [z.usp_SyncEnableChangeDataCapture](z.usp_SyncEnableChangeDataCapture.md) | Enables CDC on a database and table with the `SchemaZSync` prefix |
| [z.usp_SyncDisableChangeDataCapture](z.usp_SyncDisableChangeDataCapture.md) | Disables CDC on a table |
| [z.usp_SyncDisableChangeDataCaptureOnDB](z.usp_SyncDisableChangeDataCaptureOnDB.md) | Stops CDC capture jobs and disables CDC on a database |

## Data initialization procedures

| Object | Responsibility |
| --- | --- |
| [z.usp_DataInitialization_SyncConnection](z.usp_DataInitialization_SyncConnection.md) | Seeds the reserved `ConnectionID = 1` (`local`) row during System post |
| [z.usp_DataInitialization_SyncFilter](z.usp_DataInitialization_SyncFilter.md) | Seeds the ten built-in filter definitions (`FilterID` `1`–`10`) during System post |
