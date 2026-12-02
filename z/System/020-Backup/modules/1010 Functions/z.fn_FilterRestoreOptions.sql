/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Backup/modules/1010%20Functions/z.fn_FilterRestoreOptions.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Backup/docs/reference/z.usp_RestoreDatabase.md#extra-restore-options-and-readable-sql

Removes procedure-managed clauses from optional RESTORE WITH options while preserving remaining top-level clauses verbatim.
*/
create or alter function z.fn_FilterRestoreOptions(@OtherRestoreOptions nvarchar(max))
returns nvarchar(max)
as
begin
	if nullif(trim(translate(@OtherRestoreOptions, nchar(9) + nchar(10) + nchar(11) + nchar(12) + nchar(13), N'     ')), N'') is null
		return null;

	declare	@OptPos int = 1, @OptLen int = datalength(@OtherRestoreOptions) / 2, @ClauseStart int = 1,
			@InSingleQuote bit = 0, @InBracket bit = 0, @InLineComment bit = 0, @BlockCommentDepth int = 0, @ParenDepth int = 0,
			@HasStrippedOption bit = 0, @KeptOptions nvarchar(max) = N'',
			@TrimStart int, @TrimEnd int, @Clause nvarchar(max), @CleanPos int, @CleanLen int, @TokenStart int,
			@Token nvarchar(128), @Ch nchar(1), @NextCh nchar(1);

	while @OptPos <= @OptLen + 1
	begin
		select	@Ch = iif(@OptPos <= @OptLen, substring(@OtherRestoreOptions, @OptPos, 1), null),
				@NextCh = iif(@OptPos < @OptLen, substring(@OtherRestoreOptions, @OptPos + 1, 1), null);

		if @InLineComment = 1
		begin
			if @Ch in (nchar(10), nchar(13)) or @OptPos > @OptLen
				select	@InLineComment = 0;
			select	@OptPos += 1;
			continue;
		end
		if @BlockCommentDepth > 0
		begin
			if @Ch = N'/' and @NextCh = N'*'
				select	@BlockCommentDepth += 1, @OptPos += 2;
			else if @Ch = N'*' and @NextCh = N'/'
				select	@BlockCommentDepth -= 1, @OptPos += 2;
			else
				select	@OptPos += 1;
			continue;
		end
		if @InSingleQuote = 1
		begin
			if @Ch = N'''' and @NextCh = N''''
				select	@OptPos += 2;
			else if @Ch = N''''
				select	@InSingleQuote = 0, @OptPos += 1;
			else
				select	@OptPos += 1;
			continue;
		end
		if @InBracket = 1
		begin
			if @Ch = N']' and @NextCh = N']'
				select	@OptPos += 2;
			else if @Ch = N']'
				select	@InBracket = 0, @OptPos += 1;
			else
				select	@OptPos += 1;
			continue;
		end

		if @OptPos > @OptLen or (@Ch = N',' and @ParenDepth = 0)
		begin
			select	@TrimStart = @ClauseStart, @TrimEnd = @OptPos - 1;
			while @TrimStart <= @TrimEnd and unicode(substring(@OtherRestoreOptions, @TrimStart, 1)) in (9, 10, 11, 12, 13, 32)
				select	@TrimStart += 1;
			while @TrimEnd >= @TrimStart and unicode(substring(@OtherRestoreOptions, @TrimEnd, 1)) in (9, 10, 11, 12, 13, 32)
				select	@TrimEnd -= 1;

			if @TrimStart <= @TrimEnd
			begin
				select	@Clause = substring(@OtherRestoreOptions, @TrimStart, @TrimEnd - @TrimStart + 1),
						@CleanPos = 1, @CleanLen = @TrimEnd - @TrimStart + 1, @Token = N'';
				while @CleanPos <= @CleanLen
				begin
					select	@Ch = substring(@Clause, @CleanPos, 1),
							@NextCh = iif(@CleanPos < @CleanLen, substring(@Clause, @CleanPos + 1, 1), null);
					if unicode(@Ch) in (9, 10, 11, 12, 13, 32)
						select	@CleanPos += 1;
					else if @Ch = N'-' and @NextCh = N'-'
					begin
						select	@CleanPos += 2;
						while @CleanPos <= @CleanLen and unicode(substring(@Clause, @CleanPos, 1)) not in (10, 13)
							select	@CleanPos += 1;
					end
					else if @Ch = N'/' and @NextCh = N'*'
					begin
						select	@CleanPos += 2, @BlockCommentDepth = 1;
						while @CleanPos <= @CleanLen and @BlockCommentDepth > 0
						begin
							if substring(@Clause, @CleanPos, 2) = N'/*'
								select	@BlockCommentDepth += 1, @CleanPos += 2;
							else if substring(@Clause, @CleanPos, 2) = N'*/'
								select	@BlockCommentDepth -= 1, @CleanPos += 2;
							else
								select	@CleanPos += 1;
						end
						select	@BlockCommentDepth = 0;
					end
					else
						break;
				end
				select	@TokenStart = @CleanPos;
				while @CleanPos <= @CleanLen and substring(@Clause, @CleanPos, 1) collate Latin1_General_100_BIN2 like N'[0-9A-Za-z_]'
					select	@CleanPos += 1;
				if @CleanPos > @TokenStart and @CleanPos - @TokenStart <= 32
					select	@Token = lower(substring(@Clause, @TokenStart, @CleanPos - @TokenStart) collate Latin1_General_100_CI_AS);

				if @Token in (N'recovery', N'norecovery', N'standby', N'replace', N'file', N'move')
					select	@HasStrippedOption = 1;
				else
					select	@KeptOptions += iif(@KeptOptions = N'', N'', N', ') + @Clause;
			end
			select	@ClauseStart = @OptPos + 1, @OptPos += 1;
			continue;
		end

		if @Ch = N''''
			select	@InSingleQuote = 1, @OptPos += 1;
		else if @Ch = N'['
			select	@InBracket = 1, @OptPos += 1;
		else if @Ch = N'-' and @NextCh = N'-'
			select	@InLineComment = 1, @OptPos += 2;
		else if @Ch = N'/' and @NextCh = N'*'
			select	@BlockCommentDepth = 1, @OptPos += 2;
		else
		begin
			if @Ch = N'('
				select	@ParenDepth += 1;
			else if @Ch = N')' and @ParenDepth > 0
				select	@ParenDepth -= 1;
			select	@OptPos += 1;
		end
	end

	return iif(@HasStrippedOption = 1, nullif(@KeptOptions, N''), @OtherRestoreOptions);
end;
