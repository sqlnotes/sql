# Deployment process

[Installer guide](readme.md) · [Install and update](deploy.md) · [Metadata reference](reference.md) · [Preview and verification](testing.md) · [System guide](../System/docs/readme.md)

The installer applies local SQL files in a predictable order, skips eligible scripts that have already succeeded unchanged, and keeps a history of each update. Use this page to understand repeat deployments, add a migration, or decide what to do after a failure. For commands and connection options, start with [install and update](deploy.md).

## Execution order

Every folder in a deployment tree follows the same recursive execution order—from the root `System` folder down through each child subsystem and nested subfolder:

```mermaid
flowchart LR
    Pre["1. pre/ (always runs)"] --> Base["2. baseline/ (initial schema)"]
    Base --> Ver["3. versions/ (numeric order)"]
    Ver --> Mod["4. modules/ (functions, views, triggers, procs)"]
    Mod --> Files["5. Direct .sql files (alphabetical)"]
    Files --> Child["6. Child folders / subsystems (alphabetical, recursive)"]
    Child --> Post["7. post/ (always runs last)"]

    Skip["Ignored: docs/ (never deployed) · tests/ (only with -RunTests)"]
```

- **Within any folder**: Reserved stage folders always run in the fixed order `pre` → `baseline` → `versions` → `modules` → direct `.sql` files → other child folders → `post`.
- **When a folder has both `.sql` files and subfolders**: Direct `.sql` files in that folder run first in case-insensitive alphabetical order, followed by subfolders in case-insensitive alphabetical order (each subfolder then runs its own contents recursively). Inside stage folders such as `modules/` or `baseline/`, numeric prefixes (for example `1010 Functions`, `1020 Views`, `1050 Triggers`, `1070 Procedures`) control execution order alphabetically.
- **Version folders (`versions/`)**: Direct numeric subfolders under `versions/` sort by version number (for example `0.0.1`, `0.0.2`, `0.0.10`), not plain text order. The installed version and any newer versions are visited, and unchanged scripts normally skip through hash checking.
- **Reserved vs. subsystem folders**: Only nonreserved children of a subsystem root become separately owned and versioned systems. Reserved names are `pre`, `baseline`, `versions`, `modules`, `post`, `tests`, and `docs`. Descendants inside a reserved stage organize that stage's scripts under the same owner. `docs` is ignored; linked/reparse-point folders and invalid version paths are rejected.
- **Overall Schema Z order**: `System` runs `pre` through its own `modules` and direct `.sql` files first; then each numbered child subsystem runs its full recursive lifecycle in order (`010-Jobs`, `010-Partition`, `010-Security`, `010-Trace`, `020-AsyncChannel`, `020-Backup`, `020-Monitoring`, `020-Sync`, `020-TaskQueue`, `030-CopyMoveSwap`); finally, `System/post` runs last (reconciling the hourly general-maintenance job and running data initialization). A shared numeric prefix groups subsystems with no ordering dependency between them while still sorting alphabetically.

Implementation files: [`Deploy.ps1`](../Deploy.ps1), [`Deploy.Common.ps1`](../Deploy.Common.ps1), and [`Deploy.sql`](../Deploy.sql).

## Baselines, versions, and identities

The installer reads each subsystem's installed version independently. A fresh or unversioned subsystem starts at `0.0.0`. Only direct numeric children of `versions/` determine the supported version range.

```mermaid
flowchart TD
    VCheck{"Does subsystem have numeric versions/ folders?"}
    VCheck -- "No" --> NoVer["Include baseline; run eligible non-version scripts in versions/ if present"]
    VCheck -- "Yes" --> Inst{"Installed version vs. retained range [first..latest]"}
    Inst -- "Fresh, 0.0.0, or == first" --> IncBase["Include baseline + visit first through latest"]
    Inst -- "first < installed <= latest" --> SkipBase["Skip baseline (incl. baseline pre/post) + visit installed through latest"]
    Inst -- "0.0.0 < installed < first or > latest" --> Reject["Reject deployment before executing scripts"]
```

| Installed state | Baseline | Version folders visited |
| --- | --- | --- |
| No version folders | Included | None. Eligible non-version scripts in `versions/` still run. |
| Fresh, `0.0.0`, or equal to the first retained version | Included | First through latest |
| Above the first version and at or below the latest | Skipped, including its `pre`/`post` scripts | Installed through latest |
| Nonzero and below the first version, or above the latest | Deployment rejected | None |

An installation below the retained version floor requires reinstallation. Hash checking applies to eligible ordinary scripts. Eligible `pre`/`post` scripts run on every deployment.

### Baseline, migrations, and rebasing

The baseline contains complete initial table definitions and can be deployed without version folders. During initial-version development, put the initial columns, constraints, and indexes directly in those definitions. Keep incremental upgrades in version folders.

After that initial definition is established, preserve it. Put each subsequent schema change in the appropriate version folder, including `CREATE TABLE` for a new table. For example, an existing `0.0.0` installation receives a guarded `0.0.1` migration, whereas an empty installation receives the complete initial baseline and the guarded `0.0.1` migration detects the already-present schema and performs no changes. A later `0.0.2` column addition belongs in its migration rather than an edit to the baseline; fresh installations reach that version by applying later migrations after baseline creation.

A deliberate rebase replaces the baseline with the complete schema at the new supported floor and consolidates older migrations. Plan explicitly for existing unversioned databases because the installer also uses `0.0.0` for a fresh installation.

`CodeBase` uses paths such as `/System/010-Partition`. SQL derives `SystemID` as a `uniqueidentifier` from the MD5 hash of `trim(lower(CodeBase))`. Case and outer-space aliases share identity according to SQL normalization and collation; paths are not normalized independently by PowerShell. Renaming any subsystem folder—including its numeric prefix—changes its `CodeBase` identity, initializing a new subsystem owner and hash set so guarded baselines become eligible under the new owner while existing history remains under the former path. The installer does not remap historical owners or carry versions forward across renames; review baseline replay before updating an existing installation.

## Hashes and logs

Every executed product script, including `pre`/`post`, gets a SHA-256 digest from UTF-8 encoding of the original decoded file text. It is a content hash, not a hash of SQLcmd-expanded or sanitized SQL. Hashes are scoped to the subsystem owner.

Only current successful hashes skip eligible scripts. `pre`/`post` always execute within an eligible subtree, even if their hashes exist. Failed content retries. Identical contents share a canonical first filename; filenames alone do not determine identity.

Stored source text is replaced with `***` when it contains the keywords `password` or `encryption`. This limits what is recorded in deployment metadata; it does not change the SQL that executes or reliably detect every secret. Keep secret values out of source files.

Logs reference owner and hash and retain failure text and UTC timestamps. Pruning deactivates obsolete hashes, preserving history and successful baseline/version rows. `Test` batches have `NULL` hashes and no retained source content.

## Transactions, locking, and failures

Bootstrap table creation and individual metadata begin and complete operations are transactional. After bootstrap, the metadata connection takes the exclusive session-owned application lock `z.Deploy` with zero wait. A competing installer using the same lock fails promptly. Bootstrap runs before the lock is taken. The shared System semaphore procedures are installed later by `System` module traversal.

Product files execute through separate SQL execution connections. Each starts with standard session options and an open-transaction guard and ends with an open-transaction rollback and error guard. A file manages its own transaction. The entire deployment is not atomic; successful prior files and child subsystems remain applied after a later failure.

Versions advance only on successful subsystem completion. Incomplete ancestors are marked failed when a child fails; completed siblings retain success. Investigate the failed log and partial state before retry. `-DisableHashChecking` does not override baseline or version eligibility.

## Upgrade notes

- **Legacy deployment lock (`1-z.Deploy` vs. `z.Deploy`)**: Finish active installations before upgrading from an older installer. Earlier installers acquired the slot lock `1-z.Deploy`, whereas this version acquires `z.Deploy`, so the two versions can hold different locks at the same time. Let routines using the earlier semaphore format release their permits or disconnect before the System semaphore helpers are replaced. See [z.usp_AcquireSemaphore](../System/docs/reference/z.usp_AcquireSemaphore.md).
