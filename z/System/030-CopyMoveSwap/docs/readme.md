# CopyMoveSwap

[System documentation](../../docs/readme.md)

`030-CopyMoveSwap` provides five operational workflows built on `/System`, `/System/010-Partition`, `/System/010-Security`, and `/System/020-Sync`:

| Guide | Procedures | Purpose |
| --- | --- | --- |
| [Database copy](copy-database.md) | `z.usp_CopyDatabasePrepare`, `z.usp_CopyDatabaseSync`, `z.usp_CopyDatabaseFinalize`, `z.usp_CopyDatabaseCleanup` | Copy a database into a pre-created target database on the same SQL Server instance using Change Tracking sync and idempotent metadata deployment |
| [Online filegroup migration](move-filegroup.md) | `z.usp_MoveFileGroupPrepare`, `z.usp_MoveFileGroupSync`, `z.usp_MoveFileGroupCutover`, `z.usp_MoveFileGroupCleanup` | Evacuate all supported single-filegroup non-partitioned and partitioned tables from one filegroup to another with minimal cutover downtime |
| [Move or rebuild indexed views](move-indexed-view.md) | `z.usp_MoveIndexedView` | Move an indexed view's clustered and nonclustered indexes to another filegroup or partition scheme (or change compression) via `DROP_EXISTING = ON` |
| [Online table rebuild & move](move-table.md) | `z.usp_MoveTablePrepare`, `z.usp_MoveTableSync`, `z.usp_MoveTableCutover`, `z.usp_MoveTableCleanup` | Rebuild or relocate individual tables online via Change Tracking before a brief locked cutover |
| [Atomic table swap](swap-table.md) | `z.usp_SwapTable`, `z.usp_SwapTables` | Standalone atomic single- and multi-table swaps preserving constraints, indexes, triggers, and identity continuity |

## Shared architecture

- **Metadata reuse**: `MoveTable*`, `MoveFileGroup*`, and `CopyDatabase*` reuse `/System/020-Sync` tables (`z.SyncConnection`, `z.SyncPublication`, `z.SyncConfig`, `z.SyncProgress`, `z.SyncHistory`) with campaign metadata stored in `z.SyncPublication.Description` JSON and no extra metadata tables.
- **Compatibility**: Requires SQL Server 2019 (15.x) or later.
- **Permissions**: Copy object permissions onto manually prepared replacement tables with [`z.usp_CopyObjectPermission`](../../010-Security/docs/reference/z.usp_CopyObjectPermission.md); `MoveTableCutover` / `MoveFileGroupCutover` and `CopyDatabaseFinalize` handle permission and ownership deployment automatically.
