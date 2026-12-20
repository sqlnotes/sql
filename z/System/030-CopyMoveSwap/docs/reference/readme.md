# Framework reference

[CopyMoveSwap](../readme.md)

Choose a procedure below for exact parameter contracts, defaults, result sets, transaction rules, permissions, and dependencies. Start with [usage and workflow patterns](../usage.md) for end-to-end examples, and see [architecture and limitations](../architecture.md) for workflow selection, lifecycle diagrams, shared `020-Sync` metadata contracts, and operational limits.

## Atomic table swap

| Object | Responsibility |
| --- | --- |
| [z.usp_SwapTable](z.usp_SwapTable.md) | Atomically swaps a single source table with a pre-populated replacement table in the same schema within a caller transaction |
| [z.usp_SwapTables](z.usp_SwapTables.md) | Atomically swaps a JSON batch of related tables in one database, deduplicating shared foreign keys so each is dropped and recreated once |

## Online table rebuild & move

| Object | Responsibility |
| --- | --- |
| [z.usp_MoveTablePrepare](z.usp_MoveTablePrepare.md) | Creates a replacement shadow table with indexes, enables Change Tracking, deploys the temporary Sync interface, and registers `020-Sync` metadata |
| [z.usp_MoveTableSync](z.usp_MoveTableSync.md) | Synchronizes prepared table-move configs outside any transaction via `z.usp_SyncPublication` (whole publication) or `z.usp_SyncOne` (single table/config) |
| [z.usp_MoveTableCutover](z.usp_MoveTableCutover.md) | Performs lossless online cutover of one or more prepared tables inside a caller transaction with semaphore wait, drain deltas, `TABLOCKX`, permission copy, and swap |
| [z.usp_MoveTableCleanup](z.usp_MoveTableCleanup.md) | Drops temporary Sync interface views, unswapped shadow tables, and optionally retained backup tables inside a caller transaction without deleting metadata history |

## Online filegroup migration

| Object | Responsibility |
| --- | --- |
| [z.usp_MoveFileGroupPrepare](z.usp_MoveFileGroupPrepare.md) | Discovers non-system objects on a source filegroup, clones single-filegroup partition schemes, and prepares a `MoveFileGroup` campaign in descending `RowCount` order |
| [z.usp_MoveFileGroupSync](z.usp_MoveFileGroupSync.md) | Validates a `MoveFileGroup` publication and synchronizes all active prepared tables via `z.usp_MoveTableSync` outside any transaction |
| [z.usp_MoveFileGroupCutover](z.usp_MoveFileGroupCutover.md) | Performs atomic `ALL`-table lossless cutover for a `MoveFileGroup` campaign inside a caller transaction and optionally drops unused source partition schemes |
| [z.usp_MoveFileGroupCleanup](z.usp_MoveFileGroupCleanup.md) | Cleans up a `MoveFileGroup` campaign inside a caller transaction, dropping unused cloned target or source partition schemes |

## Indexed view move & rebuild

| Object | Responsibility |
| --- | --- |
| [z.usp_MoveIndexedView](z.usp_MoveIndexedView.md) | Moves or rebuilds an indexed view's unique clustered and nonclustered indexes to another filegroup or partition scheme (or changes compression) via `DROP_EXISTING = ON` |

## Same-instance database copy

| Object | Responsibility |
| --- | --- |
| [z.usp_CopyDatabasePrepare](z.usp_CopyDatabasePrepare.md) | Validates target filegroups, deploys prerequisite metadata and missing tables, enables Change Tracking, deploys temporary interfaces, and registers a `CopyDatabase` campaign |
| [z.usp_CopyDatabaseSync](z.usp_CopyDatabaseSync.md) | Synchronizes active prepared tables in a `CopyDatabase` campaign via `z.usp_SyncPublication` outside any transaction |
| [z.usp_CopyDatabaseFinalize](z.usp_CopyDatabaseFinalize.md) | Runs Phase A (final `z.usp_SyncPublication` pass without source locks, interface cleanup) and Phase B (idempotent 8-step dependency-ordered metadata deployment) |
| [z.usp_CopyDatabaseCleanup](z.usp_CopyDatabaseCleanup.md) | Aborts an unfinished `CopyDatabase` campaign by dropping only campaign-owned temporary interface views/triggers and disabling configs/publication |

## Internal campaign helpers

| Object | Responsibility |
| --- | --- |
| [z.usp_MoveEnsurePublication](z.usp_MoveEnsurePublication.md) | Resolves or registers the local same-instance `z.SyncConnection` and resolves, validates, reactivates, or creates the target `z.SyncPublication` for `MoveTable`/`MoveFileGroup` |
| [z.usp_MoveFileGroupResolvePublication](z.usp_MoveFileGroupResolvePublication.md) | Validates and resolves a `MoveFileGroup` `z.SyncPublication`, its JSON description, and its local target database |
| [z.usp_CopyDatabaseResolvePublication](z.usp_CopyDatabaseResolvePublication.md) | Validates and resolves a `CopyDatabase` `z.SyncPublication`, its JSON description, and its distinct local source and target databases |
