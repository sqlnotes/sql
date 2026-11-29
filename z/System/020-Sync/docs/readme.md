# Sync

Sync provides configurable initial loads and incremental data transfer. SQL procedures
run local copies; an external application can use the config and progress APIs
to transfer data between local or remote connections. The external application is
separate from this SQL subsystem.

## Publication and config model

A publication groups configs that share source and target connections and task
limits. Each `z.SyncConfig` row has a name and optional description, and can
reference one `z.SyncPublication` through `PublicationID`. A config with a null
`PublicationID` is standalone. Use `z.usp_CreateSyncConfig` to create or update
a named config and its description.

A publication has a name, optional description, active status, and separate
task limits for initialization and incremental work. Each task limit defaults to
three. `SourceConnectionID` and `TargetConnectionID` each reference a reusable
row in `z.SyncConnection`. A null connection ID selects the Sync configuration
database for that role, as does a standalone config.

`SyncIntervalInSecond` specifies the minimum time in whole seconds between
successive starts of the same config. It defaults to 30 seconds and applies
independently to each config. Zero specifies no minimum.

### Choose the source and destination

Use connection ID `1`, named `local`, for the database that holds the Sync
configuration. Assign an explicit, unique `ConnectionID` for each additional
connection. To select another database on the same SQL Server instance, add a
connection row with `DatabaseName` and a null `ConnectionString`. For a remote
endpoint, supply its connection string and, when needed, a database override.
Connection strings are stored as plain text.

For example, to sync from the `Sales` database on the same instance into the
Sync configuration database, use a connection row with `DatabaseName = Sales`
for the publication's source and connection `1` for its target.
When the source table exists only in `Sales`, supply its table name and queries
to `z.usp_CreateSyncConfig`. The config and initialization script generators
read table metadata from the Sync configuration database.

| `ConnectionString` | `DatabaseName` | Database used |
| --- | --- | --- |
| Null | Null | The database that holds the Sync configuration |
| Null | Set | The named database on the same SQL Server instance |
| Set | Null | The database specified in the connection string or the login default |
| Set | Set | The named database on the endpoint selected by the connection string |

`z.usp_SyncGetConfig` exposes `SourceConnectionString` and `SourceDatabaseName`
for the source, and `ConnectionString` and `TargetDatabaseName` for the target.
The external transfer client applies the database override when it opens each
connection.

### Choose a filter

Set `z.SyncConfig.SyncFilterID` to the `FilterID` of the row in `z.SyncFilter`
that computes the range of source rows to copy. Each filter has an explicit
integer `FilterID`, a `Name` and a SQL `Script`. The installed filters include
snapshot, rowversion, change tracking and change data capture options. A filter
can also signal that the config needs an initialization run. For example,
choose `SyncFilterID = 1` (`RowVersion`) for a source table tracked by its
rowversion column.

The script runs in the source database with `@PublicationID`, `@ConfigID`,
`@SourceTable` and `@FilterField`. It receives the four saved `sql_variant`
values as input/output parameters `@Param1` through `@Param4`. The bit output
`@ShouldInitialize` selects the initialization query when set. For the
built-in range filters, the four slots supply the copy query's `@FromValue`,
`@ToValue`, `@FromValueAdjusted` and `@ToValueAdjusted`, in that order.

Use `z.usp_SyncEvaluateFilter` with the config ID to evaluate a filter whose
source is on the same SQL Server instance. It loads the saved parameters from
Sync progress and returns the four updated values and initialization flag. An
external client with a remote source can get the SQL text as `FilterScript`
from `z.usp_SyncGetConfig` and bind the same parameters on the source connection.

Use `z.usp_SyncOne` when both connection strings are null. It evaluates the
filter in the source database, reads the selected rows in batches and applies
them in the target database. The copy records batch progress and the run result.
An endpoint with a connection string uses the external transfer client.

### Report progress

`z.SyncProgress` keeps the current run's start and end times, batch counters,
and the last successfully saved filter parameters. At successful completion,
pass all four outputs and the run end time to `z.usp_UpdateSyncProgress`.
A null output clears that slot for a custom filter. The built-in Identity,
Field and Back5MinuteForward1Hour filters preserve their range checkpoint
when the upper bound is empty. Reporting a failed run preserves the previous
values and records the error in `z.SyncError`.

`IsInitializationCompleted` starts at 0. The local runner sets it to 1 after
a successful run, including when the filter can start incrementally. An
external client passes `@IsInitializationCompleted = 1` when reporting
successful initialization or a successful run that required none. Snapshot
filters still request an initialization query on every run.

`SourceSessionID` and `TargetSessionID` record the endpoint sessions. The
local runner uses its session for both. An external client can pass each
endpoint's session ID to `z.usp_SyncStart` or `z.usp_UpdateSyncProgress`
as it becomes available. Start captures the client hostname and client
process ID from the reporting connection, unless the client supplies
`@ClientHostName` or `@ClientHostID`.

Sync allocates config, publication and history IDs from System's
shared [`z.SeqInt`](../../docs/reference/catalog.md#zseqint) sequence. Values are
database-local and may have gaps.

## Installation and dependencies

This is an initial implementation with a fresh-install baseline only; it provides no
incremental rolling-upgrade scripts or compatibility aliases.

This is a child subsystem of System at tier 020. Guarded baseline scripts define
the tables, then foreign keys. Functions, views and procedures follow in the
modules stage. The standard System post stage invokes
`z.usp_DataInitialization_SyncFilter` and `z.usp_DataInitialization_SyncConnection`
to install missing built-in filter rows and the `local` connection. Existing
rows retain their values on repeat initialization. The subsystem uses existing
System catalog views, the Amazon RDS detection function and string-printing
procedure. SQL Server 2019 and later is the target baseline.

CDC capture-instance names use `SchemaZSync` and CDC table storage uses the
database default filegroup. To start a change tracking or CDC run,
`z.usp_SyncStart` prepares tracking in a same-instance source database or
returns setup SQL for the external client to run on its source connection.
Target initialization scripts can drop the selected target and its related
foreign keys. They stop when schema-bound dependencies reference the target,
leaving dependency removal to the caller.

## Current scope

Sync is under development. Per-config interval enforcement and external-client
integration remain open.

## Object reference

### Tables

- `z.SyncConfig`
- `z.SyncConnection`
- `z.SyncError`
- `z.SyncFilter`
- `z.SyncHistory`
- `z.SyncProgress`
- `z.SyncPublication`
- `z.SyncPublisherInitializationScript`

### Functions

- `z.fn_GetSyncRange`
- `z.fn_IsSyncInitialization`
- `z.fn_SyncCDCGetFuncationName`
- `z.fn_SyncCDCGetInstantName`
- `z.fn_SyncGetChangeDataCaptureInstanceName`
- `z.fn_SyncGetConfigName`
- `z.fn_SyncGetTableStructure`

### Views

- `z.v_SyncableTables`
- `z.v_SyncProgress`

### Procedures

- `z.usp_CreateSyncConfig`
- `z.usp_CreateSyncPublisher`
- `z.usp_DataInitialization_SyncConnection`
- `z.usp_DataInitialization_SyncFilter`
- `z.usp_ResetSyncConfig`
- `z.usp_SetSyncRowCount`
- `z.usp_SyncCopy`
- `z.usp_SyncCreatePublisherTable`
- `z.usp_SyncCreateTarget`
- `z.usp_SyncCreateTargetForJDBCBulkCopy`
- `z.usp_SyncDisableChangeDataCapture`
- `z.usp_SyncDisableChangeDataCaptureOnDB`
- `z.usp_SyncDisableChangeTracking`
- `z.usp_SyncDisableChangeTrackingOnDB`
- `z.usp_SyncEnableChangeDataCapture`
- `z.usp_SyncEnableChangeDataCaptureOnDB`
- `z.usp_SyncEnableChangeTracking`
- `z.usp_SyncEnableChangeTrackingOnDB`
- `z.usp_SyncEvaluateFilter`
- `z.usp_SyncExecuteSQL`
- `z.usp_SyncExecuteSQLScalarString`
- `z.usp_SyncExecuteSQLWithOutput`
- `z.usp_SyncGenerateConfig`
- `z.usp_SyncGenerateDataChangeCaptureQuery`
- `z.usp_SyncGenerateInitializationScript`
- `z.usp_SyncGenerateRowVersionQuery`
- `z.usp_SyncGetAllConfigIDsByPublisher`
- `z.usp_SyncGetConfig`
- `z.usp_SyncGetInitializationScript`
- `z.usp_SyncGetKafkaConfigIDsByPublisher`
- `z.usp_SyncGetLock`
- `z.usp_SyncGetTableSchema`
- `z.usp_SyncOne`
- `z.usp_SyncReleaseLock`
- `z.usp_SyncStart`
- `z.usp_UpdateSyncProgress`
