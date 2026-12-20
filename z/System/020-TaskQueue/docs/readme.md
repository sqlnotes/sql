# TaskQueue

[System documentation](../../docs/readme.md)

TaskQueue runs stored procedures in ordered parallel groups with bounded concurrency, configurable retries, and committed audit history. Tasks at the same `SortOrder` can run concurrently, while higher groups wait for every task in earlier groups to satisfy its `CompletionCondition`. SQL Server Agent supplies the workers through the [Jobs module](../../010-Jobs/docs/readme.md), and System semaphores coordinate batch changes, worker capacity, and per-task execution ownership.

- [Usage and workflow patterns](usage.md)
- [Architecture and limitations](architecture.md)
- [Framework object reference](reference/readme.md)

## How TaskQueue works

Use TaskQueue when you need a persistent list of stored-procedure work items, a cap on parallel execution, retry rules, and a record of each task's outcome. A task is one call to a stored procedure you supply that accepts a single named `@Parameters nvarchar(max)` argument. For example, several item-processing tasks can run concurrently at `SortOrder = 1`, followed by a summary task at `SortOrder = 2` once the earlier group succeeds.

TaskQueue manages scheduling, concurrency, and outcome recording, while the **calling application decides whether the recorded outcomes meet its own success criteria**. A batch status of `Completed` means the launcher finished tracking its worker jobs—not that every task succeeded. Always inspect `z.TaskQueueTasks` (`Status`, `AttemptsStarted`, `LastErrorNumber`, and `LastErrorMessage`) before treating a batch as successful.

## Prerequisites and deployment

Install TaskQueue in the coordination database that holds batch definitions, task state, and audit history. It requires SQL Server 2019 or later, the shared System foundation (sequences, error helpers, and semaphores), the [Partition module](../../010-Partition/docs/readme.md) for `z.TaskQueueLog`, and the [Jobs module](../../010-Jobs/docs/readme.md) with a running, visible local SQL Server Agent when launching batches with `z.usp_TaskQueueExecuteBatch`.

When upgrading an existing installation, drain active workers first and update external callers, job steps, and object-specific `EXECUTE` grants. Current procedure names follow `z.usp_TaskQueue<Verb><Object>` with no compatibility aliases installed; see [`post/DeprecatedObject.sql`](../post/DeprecatedObject.sql) for the retired procedure and view names and [Architecture and limitations](architecture.md#upgrade-and-migration-notes) for `0.0.1` schema migration behavior.
