# CopyMoveSwap

[System documentation](../../docs/readme.md)

CopyMoveSwap provides five operational workflows for atomic table swaps, online Change Tracking table rebuilds, online filegroup evacuation, indexed view relocation, and same-instance database copying—built on `/System`, `/System/010-Partition`, `/System/010-Security`, and `/System/020-Sync`.

- [Usage and workflow patterns](usage.md)
- [Architecture and limitations](architecture.md)
- [Framework object reference](reference/readme.md)

## Operational workflows

| Workflow | Procedures | Purpose |
| --- | --- | --- |
| Atomic table swap | `z.usp_SwapTable`, `z.usp_SwapTables` | Standalone atomic single- and multi-table swaps preserving constraints, indexes, triggers, and identity continuity under the original table names |
| Online table rebuild & move | `z.usp_MoveTablePrepare`, `z.usp_MoveTableSync`, `z.usp_MoveTableCutover`, `z.usp_MoveTableCleanup` | Rebuild or relocate individual tables online via Change Tracking (`020-Sync`) before a brief locked lossless cutover |
| Online filegroup migration | `z.usp_MoveFileGroupPrepare`, `z.usp_MoveFileGroupSync`, `z.usp_MoveFileGroupCutover`, `z.usp_MoveFileGroupCleanup` | Evacuate all supported single-filegroup non-partitioned and partitioned tables from one filegroup to another under a single campaign |
| Indexed view move & rebuild | `z.usp_MoveIndexedView` | Move an indexed view's clustered and nonclustered indexes to another filegroup or partition scheme (or change compression) via `DROP_EXISTING = ON` |
| Same-instance database copy | `z.usp_CopyDatabasePrepare`, `z.usp_CopyDatabaseSync`, `z.usp_CopyDatabaseFinalize`, `z.usp_CopyDatabaseCleanup` | Copy a database into a pre-created target database on the same SQL Server instance using Change Tracking sync and idempotent metadata deployment |

## Shared metadata and prerequisites

- **Metadata reuse (`020-Sync`)**: `MoveTable*`, `MoveFileGroup*`, and `CopyDatabase*` reuse [`020-Sync`](../../020-Sync/docs/readme.md) tables (`z.SyncConnection`, `z.SyncPublication`, `z.SyncConfig`, `z.SyncProgress`, `z.SyncHistory`) with campaign metadata stored in `z.SyncPublication.Description` JSON and no extra metadata tables.
- **SQL Server version**: Requires SQL Server 2019 (15.x) or later and the shared System foundation. Online workflows (`MoveTable*`, `MoveFileGroup*`, `CopyDatabase*`) require database-level Change Tracking enabled on the source database before preparation.
- **Permissions and ownership**: Callers need schema/object DDL permissions (`ALTER`, `CONTROL` / `TAKE OWNERSHIP`, or `db_owner` for `EXECUTE AS` triggers, `DBCC CHECKIDENT`, and cross-database metadata deployment). Copy object permissions onto manually prepared replacement tables with [`z.usp_CopyObjectPermission`](../../010-Security/docs/reference/z.usp_CopyObjectPermission.md) before calling `z.usp_SwapTable` or `z.usp_SwapTables`; `z.usp_MoveTableCutover`, `z.usp_MoveFileGroupCutover`, and `z.usp_CopyDatabaseFinalize` handle permission and ownership deployment automatically.
