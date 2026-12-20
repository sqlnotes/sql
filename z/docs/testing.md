# Preview and verification

[Installer guide](readme.md) · [Install and update](deploy.md) · [Deployment process](deployment-process.md) · [Metadata reference](reference.md) · [System guide](../System/docs/readme.md)

Use a preview to review the planned files before an installation, then query deployment history to check what ran and where an update failed. These checks describe installation progress; verify the feature you intend to use separately.

## Preview

```powershell
./z/Deploy.ps1 -ServerName localhost -DatabaseName SchemaZ_Example -ShowPlan
```

The command returns ordered steps showing each file's stage, owner, path, and version. It does not connect to SQL Server. Because it cannot read installed versions, an actual update may skip files included in this preview.

## Inspect installed state

Execute read-only checks in the deployed database:

```sql
-- Installed subsystem versions
select SystemID, CodeBase, Version, Date
from z.Systems
order by CodeBase;

-- Recent deployment batches
select top (20) b.BatchID, s.CodeBase, b.SystemVersion, b.HasError, b.StartDate, b.EndDate
from z.SystemUpdateBatch b
	inner join z.Systems s on s.SystemID = b.SystemID
order by b.BatchID desc;

-- Failed or unfinished script executions with subsystem path and filename
select s.CodeBase, b.SystemVersion, l.BatchID, l.BatchLogID, h.FileName,
	l.ErrorMessage, l.StartDate, l.EndDate
from z.SystemUpdateBatchLog l
	inner join z.SystemUpdateBatch b on b.BatchID = l.BatchID
	inner join z.Systems s on s.SystemID = l.SystemID
	left join z.SystemScriptHash h on h.SystemID = l.SystemID and h.FileHash = l.FileHash
where l.ErrorMessage is not null or l.EndDate is null
order by l.BatchID desc, l.BatchLogID;
```

A successful deployment log demonstrates script execution, not complete correctness of every administrative feature. Verify the specific feature and target permissions needed by the application.

## Test-only mode

Use `-RunTests` to run a separately maintained SQL test tree. It executes SQL in reserved `tests` folders and records the results as `Test` batches (`FileHash is null`), without changing installed subsystem versions or dates. This mode still connects to the database, prepares deployment metadata, and executes the supplied SQL.

```powershell
# Preview test scripts first, then run against a disposable database
./z/Deploy.ps1 -ServerName localhost -DatabaseName SchemaZ_Test -RootPath ./path/to/tests -RunTests -ShowPlan
./z/Deploy.ps1 -ServerName localhost -DatabaseName SchemaZ_Test -RootPath ./path/to/tests -RunTests
```

The published tree does not ship a regression suite. Point `-RootPath` at a separately maintained test tree if using this facility, preview first, and use a disposable target. Test mode does not automatically create or clean up a disposable database or undo test statements.
