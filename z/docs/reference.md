# Deployment metadata reference

[Installer guide](readme.md) · [Install and update](deploy.md) · [Deployment process](deployment-process.md) · [Preview and verification](testing.md) · [System guide](../System/docs/readme.md) · [Source](../Deploy.sql)

Deployment metadata answers three questions: which subsystem versions are installed, which files have already succeeded unchanged, and what happened during each update. Use the tables to inspect that history. The procedures are the installer's internal interface for recording progress; callers normally run [`Deploy.ps1`](deploy.md) rather than invoking these procedures directly.

## Data model

```mermaid
erDiagram
    z_Systems ||--o{ z_SystemUpdateBatch : "SystemID"
    z_Systems ||--o{ z_SystemScriptHash : "SystemID"
    z_Systems ||--o{ z_SystemUpdateBatchLog : "SystemID"
    z_SystemUpdateBatch ||--o{ z_SystemUpdateBatchLog : "BatchID"
    z_SystemScriptHash ||--o{ z_SystemUpdateBatchLog : "SystemID, FileHash"

    z_Systems {
        uniqueidentifier SystemID PK
        nvarchar CodeBase
        varchar Version
        datetime Date
    }
    z_SystemUpdateBatch {
        bigint BatchID PK
        uniqueidentifier SystemID FK
        varchar SystemVersion
        bit HasError
        datetime StartDate
        datetime EndDate
    }
    z_SystemScriptHash {
        bigint ScriptHashID PK
        uniqueidentifier SystemID FK,UK
        varbinary FileHash UK
        nvarchar FileName
        nvarchar FileContent
        datetime CreationDate
        bit IsCurrent
        bit HasSucceeded
    }
    z_SystemUpdateBatchLog {
        bigint BatchID PK,FK
        bigint BatchLogID PK
        uniqueidentifier SystemID FK
        varbinary FileHash FK
        nvarchar ErrorMessage
        datetime StartDate
        datetime EndDate
    }
```

## Tables

Bootstrap creates missing current-schema tables inside a transaction; it does not migrate older incompatible schemas. All dates are UTC `datetime` values. Installer logins need schema/DDL and metadata access; there are no automatically granted application roles.

### `z.Systems`

Tracks the last successfully completed version of each subsystem owner.

| Column | Type | Required | Constraints and meaning |
| --- | --- | --- | --- |
| `SystemID` | `uniqueidentifier` | Yes | Primary key (`PK_z_Systems`); checked (`CK_z_Systems_SystemID`) against `convert(uniqueidentifier, hashbytes('MD5', trim(lower(CodeBase))))`. |
| `CodeBase` | `nvarchar(4000)` | Yes | Subsystem folder path such as `/System` or `/System/020-Sync`. |
| `Version` | `varchar(100)` | Yes | Last successfully completed version (`0.0.0` when unversioned or newly registered). |
| `Date` | `datetime` | Yes | UTC timestamp of registration or last successful completion. |

### `z.SystemUpdateBatch`

Records one deployment or `Test` batch for a subsystem owner and whether it finished with an error.

| Column | Type | Required | Constraints and meaning |
| --- | --- | --- | --- |
| `BatchID` | `bigint` | Yes | Identity primary key (`PK_z_SystemUpdateBatch`). |
| `SystemID` | `uniqueidentifier` | Yes | Foreign key (`FK_z_SystemUpdateBatch_SystemID`) to `z.Systems(SystemID)`. |
| `SystemVersion` | `varchar(100)` | Yes | Target version for the batch, or `'Test'` for `-RunTests` batches. |
| `HasError` | `bit` | Yes | Default `0`; set to `1` when any script fails or `z.usp_FailDeployment` runs. |
| `StartDate` | `datetime` | Yes | Default `getutcdate()`; UTC batch start time. |
| `EndDate` | `datetime` | No | UTC completion or failure time (`NULL` while in progress or aborted). |

### `z.SystemScriptHash`

Stores unique 32-byte SHA-256 content hashes per subsystem owner with sanitized source text (`large value types out of row` enabled).

| Column | Type | Required | Constraints and meaning |
| --- | --- | --- | --- |
| `ScriptHashID` | `bigint` | Yes | Identity primary key (`PK_z_SystemScriptHash`). |
| `SystemID` | `uniqueidentifier` | Yes | Foreign key (`FK_z_SystemScriptHash_SystemID`) to `z.Systems(SystemID)`; part of unique index `IX_z_SystemScriptHash_SystemID_FileHash`. |
| `FileHash` | `varbinary(32)` | Yes | 32-byte SHA-256 content hash (`CK_z_SystemScriptHash_FileHash`); unique per `SystemID`. |
| `FileName` | `nvarchar(max)` | Yes | Canonical first relative filename recorded for this content hash. |
| `FileContent` | `nvarchar(max)` | Yes | Recorded script text (replaced with `***` when containing `password` or `encryption`). |
| `CreationDate` | `datetime` | Yes | Default `getutcdate()`; UTC timestamp when first recorded. |
| `IsCurrent` | `bit` | Yes | Default `1`; pruning marks obsolete hashes `0` while keeping history. |
| `HasSucceeded` | `bit` | Yes | Default `0`; set to `1` when execution completes without error. Controls normal skip decisions together with `IsCurrent`. |

### `z.SystemUpdateBatchLog`

Records per-file execution entries and error messages inside each batch (`large value types out of row` enabled).

| Column | Type | Required | Constraints and meaning |
| --- | --- | --- | --- |
| `BatchID` | `bigint` | Yes | Composite primary key (`PK_z_SystemUpdateBatchLog`) and FK to `z.SystemUpdateBatch(BatchID)`. |
| `BatchLogID` | `bigint` | Yes | Identity column; second column of `PK_z_SystemUpdateBatchLog`. |
| `SystemID` | `uniqueidentifier` | Yes | FK to `z.Systems(SystemID)` and composite FK with `FileHash` to `z.SystemScriptHash(SystemID, FileHash)`. |
| `FileHash` | `varbinary(32)` | No | 32-byte SHA-256 hash (`CK_z_SystemUpdateBatchLog_FileHash`), or `NULL` for `Test` batches. |
| `ErrorMessage` | `nvarchar(max)` | No | Captured error message on failure; `NULL` on success. |
| `StartDate` | `datetime` | Yes | Default `getutcdate()`; UTC script start time. |
| `EndDate` | `datetime` | No | UTC script completion time (`NULL` if aborted mid-script). |

History does not expire automatically. Join `z.SystemUpdateBatchLog` to `z.SystemUpdateBatch`, `z.Systems`, and `z.SystemScriptHash` to inspect failures by subsystem and filename (see [preview and verification](testing.md#inspect-installed-state)).

## Procedure contracts

Metadata procedures are intended for `Deploy.ps1`. Calling them directly does not acquire the deployment lock automatically. Write procedures use `set nocount, xact_abort on;` and local transactions where shown in [`Deploy.sql`](../Deploy.sql); rollback on error can affect an outer caller transaction.

### `z.usp_CreateDatabaseUpdateLog`

Starts or finishes a file's deployment-log entry, creating a batch first when `@BatchID = -1`.

```text
@BatchID bigint output
@BatchLogID bigint output
@SystemID uniqueidentifier
@SystemVersion varchar(100) = null
@FileHash varbinary(32) = null
@FileName nvarchar(max) = null
@FileContent nvarchar(max) = null
@ErrorMessage nvarchar(max) = null
```

- Pass `@BatchID = -1` to create a batch and `@BatchLogID = -1` to start a file log; otherwise the call finishes the identified log. `BatchID` and `BatchLogID` are returned both through `OUTPUT` parameters and as a single-row result set.
- Supply `@FileHash`, `@FileName`, and `@FileContent` for product scripts; `Test` batches must not supply `@FileHash`.
- Completing a log with no error marks the hash `HasSucceeded = 1`. Supplying `@ErrorMessage` sets `HasError = 1` on the batch. Transactional.

### `z.usp_AcquireDeploymentLock`

Reserves the target database for one cooperating installer connection at a time.

```text
(no parameters)
```

- Acquires the exclusive session-owned application lock `z.Deploy` with zero wait; acquisition failure raises error `51000`.
- Returns no result set. Release with `z.usp_ReleaseDeploymentLock` on the same connection or close the connection.

### `z.usp_ReleaseDeploymentLock`

Ends the current connection's installer reservation so another installation can proceed.

```text
(no parameters)
```

- Attempts to release the connection's `z.Deploy` session lock and suppresses caught cleanup exceptions. Returns no result set. Disconnection also releases a session-owned lock.

### `z.usp_GetDeploymentSystems`

Lists all installed subsystem versions, or looks up the owner for one deployment path.

```text
@CodeBase nvarchar(4000) = null
```

- Omit `@CodeBase` to return all owners, or supply a path to look up one. Returns `SystemID`, `CodeBase`, and `Version`.
- Read-only. Empty or overlong inputs and identity collisions raise an error.

### `z.usp_BeginDeployment`

Opens a deployment batch for a subsystem and target version without yet advancing the installed version.

```text
@CodeBase nvarchar(4000)
@Version varchar(100)
```

- Registers a new owner at `0.0.0` when absent, creates a batch in `z.SystemUpdateBatch`, and returns `BatchID` and `SystemID`.
- Transactional. Identity collisions raise an error.

### `z.usp_GetDeploymentHashes`

Returns the current file hashes known for a subsystem so the installer can skip unchanged successful content.

```text
@SystemID uniqueidentifier
```

- Returns `FileHash` and `HasSucceeded` for all `IsCurrent = 1` rows of `@SystemID`. Read-only; raises an error for an unknown owner.

### `z.usp_RemoveDeploymentHash`

Retires an obsolete file hash from current skip decisions while retaining its history.

```text
@SystemID uniqueidentifier
@FileHash varbinary(32)
```

- Marks eligible stale content `IsCurrent = 0` while keeping successful baseline/version hashes current; failed hashes can be retired. Returns no result set and deletes no history.

### `z.usp_CompleteDeployment`

Records successful completion of a subsystem update and advances its installed version.

```text
@SystemID uniqueidentifier
@Version varchar(100)
@BatchID bigint
```

- Closes an open, error-free batch and updates `z.Systems.Version` and `Date` transactionally. `Test` batches close without modifying `z.Systems.Version` or `Date`. Returns no result set.

### `z.usp_FailDeployment`

Marks a batch as failed and records its UTC end time without rolling back SQL already applied by earlier scripts.

```text
@BatchID bigint
```

- Sets `HasError = 1` and `EndDate = getutcdate()` transactionally. Raises an error for a missing batch; returns no result set.
