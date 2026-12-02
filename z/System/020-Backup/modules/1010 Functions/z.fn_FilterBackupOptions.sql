/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Backup/modules/1010%20Functions/z.fn_FilterBackupOptions.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Backup/docs/reference/z.usp_BackupDatabase.md#additional-backup-options

Removes comments and procedure-managed clauses from optional BACKUP options.
*/
create or alter function z.fn_FilterBackupOptions(@OtherBackupOptions nvarchar(max))
returns nvarchar(max)
as
begin
	if @OtherBackupOptions is null
		return null;

	declare	@Length int = datalength(@OtherBackupOptions) / 2, @Position int = 1,
			@TextStart int, @CommentStart int, @CommentDepth int, @ParenthesisDepth int, @NameEnd int,
			@Character nchar(1), @NextCharacter nchar(1), @ClosingDelimiter nchar(1), @CommentPair nchar(2),
			@Clause nvarchar(max), @Option nvarchar(max), @OptionName nvarchar(max), @OptionTail nvarchar(max), @FilteredOptions nvarchar(max),
			@HasSeparator bit = 0, @InvalidClause bit,
			@Whitespace nchar(5) = nchar(9) + nchar(10) + nchar(11) + nchar(12) + nchar(13);

	-- Use UTF-16 offsets for both the length and the slices, regardless of database collation.
	while @Position <= @Length + 1
	begin
		select	@TextStart = @Position, @Clause = N'', @ClosingDelimiter = null,
				@ParenthesisDepth = 0, @CommentDepth = 0, @InvalidClause = 0;

		while @Position <= @Length
		begin
			select	@Character = substring(@OtherBackupOptions collate Latin1_General_100_BIN2, @Position, 1),
					@NextCharacter = substring(@OtherBackupOptions collate Latin1_General_100_BIN2, @Position + 1, 1);

			if @ClosingDelimiter is not null
			begin
				if @Character collate Latin1_General_100_BIN2 = @ClosingDelimiter
				begin
					if @NextCharacter collate Latin1_General_100_BIN2 = @ClosingDelimiter
					begin
						select	@Position += 2;
						continue;
					end
					select	@ClosingDelimiter = null;
				end
			end
			else if @Character collate Latin1_General_100_BIN2 in (N'''', N'"', N'[')
				select	@ClosingDelimiter = iif(@Character = N'[', N']', @Character);
			else if @Character collate Latin1_General_100_BIN2 = N'-' and @NextCharacter collate Latin1_General_100_BIN2 = N'-'
			begin
				select	@Clause += substring(@OtherBackupOptions collate Latin1_General_100_BIN2, @TextStart, @Position - @TextStart);
				select	@Position += 2;
				while @Position <= @Length and unicode(substring(@OtherBackupOptions collate Latin1_General_100_BIN2, @Position, 1)) not in (10, 13)
					select	@Position += 1;
				select	@TextStart = @Position;
				continue;
			end
			else if @Character collate Latin1_General_100_BIN2 = N'/' and @NextCharacter collate Latin1_General_100_BIN2 = N'*'
			begin
				select	@CommentStart = @Position, @CommentDepth = 1;
				select	@Position += 2;
				while @Position < @Length and @CommentDepth > 0
				begin
					select	@CommentPair = substring(@OtherBackupOptions collate Latin1_General_100_BIN2, @Position, 2);
					if @CommentPair collate Latin1_General_100_BIN2 = N'/*'
						select	@CommentDepth += 1, @Position += 2;
					else if @CommentPair collate Latin1_General_100_BIN2 = N'*/'
						select	@CommentDepth -= 1, @Position += 2;
					else
						select	@Position += 1;
				end
				if @CommentDepth > 0
				begin
					select	@Position = @Length + 1;
					break;
				end
				select	@Clause += substring(@OtherBackupOptions collate Latin1_General_100_BIN2, @TextStart, @CommentStart - @TextStart) + N' ';
				select	@TextStart = @Position;
				continue;
			end
			else if @Character collate Latin1_General_100_BIN2 = N'('
				select	@ParenthesisDepth += 1;
			else if @Character collate Latin1_General_100_BIN2 = N')'
			begin
				if @ParenthesisDepth > 0
					select	@ParenthesisDepth -= 1;
				else
					select	@InvalidClause = 1;
			end
			else if @Character collate Latin1_General_100_BIN2 = N',' and @ParenthesisDepth = 0
				break;
			select	@Position += 1;
		end

		select	@Clause += substring(@OtherBackupOptions collate Latin1_General_100_BIN2, @TextStart, @Position - @TextStart);
		select	@Option = ltrim(translate(@Clause, @Whitespace, N'     ')) + N' ';
		select	@NameEnd = patindex(N'%[ (=;]%', @Option collate Latin1_General_100_BIN2);
		select	@OptionName = translate(left(@Option collate Latin1_General_100_BIN2, @NameEnd - 1),
						N'ABCDEFGHIJKLMNOPQRSTUVWXYZ', N'abcdefghijklmnopqrstuvwxyz'),
				@OptionTail = ltrim(substring(@Option collate Latin1_General_100_BIN2, @NameEnd, @Length));

		-- Only COMPRESSION takes parentheses. Leave malformed switch clauses for BACKUP to reject.
		if @InvalidClause = 1 or @ParenthesisDepth <> 0 or @ClosingDelimiter is not null or @CommentDepth > 0
			or @OptionName collate Latin1_General_100_BIN2 not in (N'compression', N'no_compression', N'differential', N'copy_only')
			or (datalength(trim(N' ;' from @OptionTail)) > 0
				and (@OptionName collate Latin1_General_100_BIN2 <> N'compression'
					or left(@OptionTail collate Latin1_General_100_BIN2, 1) <> N'('
					or right(trim(N' ;' from @OptionTail) collate Latin1_General_100_BIN2, 1) <> N')'))
			select	@FilteredOptions = isnull(@FilteredOptions + N',', N'') + @Clause;

		if @Position <= @Length
			select	@HasSeparator = 1;
		select	@Position += 1;
	end

	-- A sole empty surviving clause still represents an invalid comma list.
	if datalength(trim(translate(@FilteredOptions, @Whitespace, N'     '))) = 0
		return iif(@HasSeparator = 1, N',', null);

	return @FilteredOptions;
end
