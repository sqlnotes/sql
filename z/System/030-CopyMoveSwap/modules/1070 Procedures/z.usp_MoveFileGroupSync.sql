/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/030-CopyMoveSwap/modules/1070%20Procedures/z.usp_MoveFileGroupSync.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/030-CopyMoveSwap/docs/move-filegroup.md#zusp_movefilegroupsync

Synchronizes all active prepared tables in a MoveFileGroup campaign by delegating to
z.usp_MoveTableSync (which executes the publication via z.usp_SyncPublication) outside
any caller transaction.
*/
create or alter procedure z.usp_MoveFileGroupSync
(
	@PublicationID int = null,
	@PublicationName nvarchar(128) = null,
	@RaiseError bit = 0
)
as
begin
	set nocount, xact_abort on;
	if @@trancount > 0 or @@options & 2 = 2
		throw 50000, 'z.usp_MoveFileGroupSync cannot be executed inside an active transaction or with implicit transactions on.', 1;

	declare	@ResolvedPubID int;
	exec z.usp_MoveFileGroupResolvePublication	@PublicationID = @PublicationID,
												@PublicationName = @PublicationName,
												@ResolvedPubID = @ResolvedPubID output;

	exec z.usp_MoveTableSync	@PublicationID = @ResolvedPubID,
								@RaiseError = @RaiseError;
end
go
