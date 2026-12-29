/* =====================================================================================
   usp_OFR_ApproveAndPost
   One procedure for both interfaces:
     @Screen = 'APPROVAL'  Operational Fund Requisition Approval
     @Screen = 'ADJUST'    Operational Fund Requisition Adjust Approval

   It validates the grid, saves it, and posts the balanced journal voucher with narration,
   all in one transaction. With @PreviewOnly = 1 it returns the same journal without saving.

   Posting rules
     APPROVAL   Dr  Advance Against C&F Expense (by shipment mode)      total approved
                Cr  Cash / Bank / Employee selected on each line        grouped by account
     ADJUST     Dr  Expense heads                                       confirm amount
                Cr  Advance Against C&F Expense                         full approved advance
                Difference = Confirm - Approved, netted per account:
                  positive  -> Cr the selected account (excess spent)
                  negative  -> Dr the selected account (unspent balance)

   @LinesJson : [{"id":"<OFR_DetailsID>","amount":0.00,"source":"Cash|Bank|Employee","account":"<value>"}]
                NULL = post again from the rows already saved.
   Business errors are raised with number 50010 so the UI can show the message.
   Safe to run multiple times.
   ===================================================================================== */
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE [dbo].[usp_OFR_ApproveAndPost]
    @Screen       NVARCHAR(10),
    @OFRNo        NVARCHAR(50),
    @LinesJson    NVARCHAR(MAX) = NULL,
    @UserName     NVARCHAR(50)  = NULL,
    @VoucherDate  DATE          = NULL,
    @PreviewOnly  BIT           = 0,
    @LIP          NVARCHAR(50)  = NULL,
    @LMAC         NVARCHAR(50)  = NULL,
    @Silent       BIT           = 0      -- internal: 1 = no result sets (used when one post triggers the other)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    /* Fixed account groups in this Chart of Accounts */
    DECLARE @SubCash1    NVARCHAR(50) = N'10200400001',        -- Cash In Hand
            @SubCash2    NVARCHAR(50) = N'10200400002',        -- Cash Account - H/O
            @SubBank     NVARCHAR(50) = N'10200400003',        -- Bank Account
            @SubEmployee NVARCHAR(50) = N'10200300004',        -- Advance To Employee
            @DefaultCash NVARCHAR(50) = N'1020040000100001';   -- Cash In Hand

    DECLARE @Err NVARCHAR(1000) = NULL,
            @IsAdjust BIT = CASE WHEN @Screen = N'ADJUST' THEN 1 ELSE 0 END,
            @Period NVARCHAR(50) = CASE WHEN @Screen = N'ADJUST' THEN N'Adjust Approval' ELSE N'Requisition Approval' END;

    DECLARE @JobNo NVARCHAR(50), @ExpenseTypeID NVARCHAR(50), @EmployeeID NVARCHAR(50),
            @CustomerName NVARCHAR(300), @ApprovedUser NVARCHAR(50), @AdjustApprover NVARCHAR(50),
            @AdvanceCode NVARCHAR(50), @AdvanceName NVARCHAR(200), @ExpenseSub NVARCHAR(50),
            @ModeText NVARCHAR(200), @BranchCode NVARCHAR(50);

    DECLARE @VCode NVARCHAR(50), @VNo NVARCHAR(50), @VAutoId NUMERIC(18,0), @OldDate DATE, @OldApproved NVARCHAR(50);

    DECLARE @L TABLE (
        DetailsID NVARCHAR(50) PRIMARY KEY, HeadID NVARCHAR(50), HeadName NVARCHAR(200),
        Approved DECIMAL(18,2), Amount DECIMAL(18,2),
        Source NVARCHAR(20), Account NVARCHAR(50), AccCode NVARCHAR(50), AccName NVARCHAR(200));

    DECLARE @In TABLE (DetailsID NVARCHAR(50), Amount DECIMAL(18,2), Source NVARCHAR(20), Account NVARCHAR(50));

    DECLARE @J TABLE (
        RowNo INT IDENTITY(1,1) PRIMARY KEY, AccCode NVARCHAR(50), AccName NVARCHAR(200),
        Debit DECIMAL(18,2), Credit DECIMAL(18,2));

    DECLARE @Net TABLE (AccCode NVARCHAR(50), AccName NVARCHAR(200), Source NVARCHAR(20), Net DECIMAL(18,2));

    DECLARE @TotalApproved DECIMAL(18,2) = 0, @TotalAmount DECIMAL(18,2) = 0, @Diff DECIMAL(18,2) = 0,
            @Dr DECIMAL(18,2) = 0, @Cr DECIMAL(18,2) = 0,
            @CaseText NVARCHAR(100) = N'', @Narration NVARCHAR(1000) = N'', @Suffix NVARCHAR(300) = N'';

    /* ---------- 0. One save at a time per requisition ----------
       Locked before anything is read, so a double click or two users can never post two vouchers for one job. */
    DECLARE @LockRc INT, @Res NVARCHAR(255) = N'OFR_POST_' + ISNULL(@OFRNo, N'');
    IF @PreviewOnly = 0
    BEGIN
        BEGIN TRANSACTION;
        EXEC @LockRc = sp_getapplock @Resource = @Res, @LockMode = 'Exclusive', @LockOwner = 'Transaction', @LockTimeout = 15000;
        IF @LockRc < 0
        BEGIN
            ROLLBACK TRANSACTION;
            THROW 50010, N'Another user is saving this requisition. Try again.', 1;
        END
    END

    /* ---------- 1. Header ---------- */
    IF @Screen NOT IN (N'APPROVAL', N'ADJUST') SET @Err = N'Unknown screen.';

    IF @Err IS NULL
    BEGIN
        SELECT TOP (1)
            @JobNo          = e.JobNo,
            @ExpenseTypeID  = COALESCE(NULLIF(e.ExpenseTypeID, N''), d.ExpenseTypeID),
            @EmployeeID     = e.EmployeeID,
            @ApprovedUser   = NULLIF(e.ApprovedUser, N''),
            @AdjustApprover = NULLIF(e.BillAdjustApprovalUser, N''),
            @CustomerName   = LTRIM(RTRIM(c.CustomerName))
        FROM dbo.CF_OperationalFundRequisitionEntry e
        LEFT JOIN dbo.Sep_Documentation d ON d.JobNo = e.JobNo
        LEFT JOIN dbo.Sales_Customer    c ON c.CustomerID = d.CustomerID
        WHERE e.OFRNo = @OFRNo;

        IF @JobNo IS NULL SET @Err = N'Requisition not found.';
        ELSE IF @IsAdjust = 1 AND @ApprovedUser IS NULL
            SET @Err = N'This requisition is not approved yet. Approve the advance first.';
    END

    IF @Err IS NULL
    BEGIN
        SELECT TOP (1) @AdvanceCode = NULLIF(t.AdvanceLedgerCode, N''),
                       @ExpenseSub  = NULLIF(t.ExpenseLedgerCodeNo, N''),
                       @ModeText    = LTRIM(RTRIM(s.SubsidiaryLedgerName))
        FROM dbo.CF_Def_ExpenseType t
        LEFT JOIN dbo.Acc_SubsidiaryLedger s ON s.SubsidiaryLedgerCodeNo = t.ExpenseLedgerCodeNo
        WHERE t.ExpenseTypeID = @ExpenseTypeID;

        SELECT @AdvanceName = LTRIM(RTRIM(GeneralLedgerName))
        FROM dbo.Acc_GeneralLedger WHERE GeneralLedgerCodeNo = @AdvanceCode;

        IF @AdvanceName IS NULL
            SET @Err = N'No advance ledger is set for this shipment mode. Set it in Shipment Mode Ledger Setup.';
        ELSE IF @AdvanceName LIKE N'Advance Against %'
            SET @ModeText = LTRIM(SUBSTRING(@AdvanceName, 17, 200));    -- e.g. C&F Export Expense - Sea
        SET @ModeText = ISNULL(@ModeText, N'C&F Expense');
    END

    /* ---------- 2. Existing voucher of this screen ---------- */
    IF @Err IS NULL
        SELECT @VCode = v.VoucherEntryCodeNo, @VNo = v.VoucherNo, @VAutoId = v.autoId,
               @OldDate = CAST(v.VoucherDate AS DATE), @OldApproved = NULLIF(v.IsApproved, N'')
        FROM dbo.fn_OFR_Voucher(@JobNo, @IsAdjust) v;

    SET @VoucherDate = COALESCE(@VoucherDate, @OldDate, CAST(GETDATE() AS DATE));

    IF @Err IS NULL AND @VoucherDate > CAST(GETDATE() AS DATE)
        SET @Err = N'The voucher date cannot be in the future.';

    IF @Err IS NULL AND @IsAdjust = 1
       AND EXISTS (SELECT 1 FROM dbo.fn_OFR_Voucher(@JobNo, 0) v WHERE CAST(v.VoucherDate AS DATE) > @VoucherDate)
        SET @Err = N'The approve date cannot be earlier than the advance voucher date.';

    /* ---------- 3. Lines ---------- */
    IF @Err IS NULL
    BEGIN
        INSERT INTO @L (DetailsID, HeadID, HeadName, Approved, Amount, Source, Account)
        SELECT d.OFR_DetailsID, d.ExpenseHeadID,
               LEFT(ISNULL(NULLIF(LTRIM(RTRIM(h.ExpenseHead)), ''), d.ExpenseHeadID), 200),
               ROUND(COALESCE(NULLIF(d.ActualAmount, 0), d.EstimatedAmount, 0), 2),
               ROUND(CASE
                   WHEN @IsAdjust = 0 THEN COALESCE(NULLIF(d.ActualAmount, 0), d.EstimatedAmount, 0)
                   WHEN @AdjustApprover IS NOT NULL OR ISNULL(d.AdjustApprovalAmount, 0) > 0 THEN ISNULL(d.AdjustApprovalAmount, 0)
                   ELSE ISNULL(d.BillAdjustAmount, 0) END, 2),
               /* saved rows: an old adjust row without its own account uses the account of the advance */
               CASE WHEN @IsAdjust = 1 THEN COALESCE(NULLIF(LTRIM(RTRIM(d.AdjustDetailsCashBank)), N''), d.DetailsCashBank)
                    ELSE d.DetailsCashBank END,
               CASE WHEN @IsAdjust = 1 AND NULLIF(LTRIM(RTRIM(d.AdjustDetailsCashBank)), N'') IS NOT NULL
                    THEN d.AdjustDetailsBankAccount ELSE d.DetailsBankAccount END
        FROM dbo.CF_OperationalFundRequisitionDetails d
        OUTER APPLY (SELECT TOP (1) x.ExpenseHead FROM dbo.CF_Def_ExpenseHead x
                     WHERE x.ExpenseHeadID = d.ExpenseHeadID) h
        WHERE d.OFRNo = @OFRNo;

        IF NOT EXISTS (SELECT 1 FROM @L) SET @Err = N'This requisition has no expense lines.';
    END

    IF @Err IS NULL AND @LinesJson IS NOT NULL
    BEGIN
        INSERT INTO @In (DetailsID, Amount, Source, Account)
        SELECT id, ROUND(amount, 2), LTRIM(RTRIM(source)), LTRIM(RTRIM(account))
        FROM OPENJSON(@LinesJson)
        WITH (id NVARCHAR(50) '$.id', amount DECIMAL(18,4) '$.amount',
              source NVARCHAR(20) '$.source', account NVARCHAR(50) '$.account');

        IF (SELECT COUNT(*) FROM @In) <> (SELECT COUNT(*) FROM @L)
           OR EXISTS (SELECT 1 FROM @L l WHERE NOT EXISTS (SELECT 1 FROM @In i WHERE i.DetailsID = l.DetailsID))
            SET @Err = N'The requisition lines have changed. Reload the job and try again.';
        ELSE
            UPDATE l SET l.Amount = i.Amount, l.Source = i.Source, l.Account = i.Account
            FROM @L l INNER JOIN @In i ON i.DetailsID = l.DetailsID;

        IF @IsAdjust = 0 UPDATE @L SET Approved = Amount;
    END

    /* ---------- 4. Resolve accounts ---------- */
    IF @Err IS NULL
    BEGIN
        UPDATE @L SET Source = CASE
                WHEN Source IN (N'Cash', @SubCash1, @SubCash2)                       THEN N'Cash'
                WHEN Source IN (N'Bank', @SubBank)                                   THEN N'Bank'
                WHEN Source IN (N'Employee', @SubEmployee, N'10100100001')           THEN N'Employee'
                ELSE N'' END;

        IF @LinesJson IS NULL AND @IsAdjust = 0 UPDATE @L SET Source = N'Cash' WHERE Source = N'';
        UPDATE @L SET Account = N'Cash' WHERE Source = N'Cash' AND (NULLIF(Account, N'') IS NULL OR Account = @DefaultCash);
        UPDATE @L SET Source = N'', Account = N'' WHERE @IsAdjust = 1 AND Amount = Approved;   -- no difference, no account

        UPDATE l SET l.AccCode = g.GeneralLedgerCodeNo, l.AccName = LTRIM(RTRIM(g.GeneralLedgerName))
        FROM @L l INNER JOIN dbo.Acc_GeneralLedger g
             ON g.GeneralLedgerCodeNo = CASE WHEN l.Account = N'Cash' THEN @DefaultCash ELSE l.Account END
        WHERE (l.Source = N'Cash'     AND g.SubsidiaryLedgerCodeNo IN (@SubCash1, @SubCash2))
           OR (l.Source = N'Employee' AND g.SubsidiaryLedgerCodeNo = @SubEmployee);

        /* bank heads are stored in the ledger by account number */
        UPDATE l SET l.AccCode = g.GeneralLedgerCodeNo,
                     l.AccName = LEFT(ISNULL(b.AccountName + N' (' + b.AccountNO + N')', g.GeneralLedgerName), 200)
        FROM @L l
        INNER JOIN dbo.Acc_GeneralLedger g
             ON g.SubsidiaryLedgerCodeNo = @SubBank AND g.GeneralLedgerName = l.Account
        OUTER APPLY (SELECT TOP (1) x.AccountName, x.AccountNO FROM dbo.Core_BankAccountInformation x
                     WHERE x.AccountNO = l.Account) b
        WHERE l.Source = N'Bank';

        SELECT @TotalApproved = SUM(Approved), @TotalAmount = SUM(Amount) FROM @L;
        SET @Diff = @TotalAmount - @TotalApproved;
    END

    /* ---------- 5. Validate ---------- */
    IF @Err IS NULL AND @IsAdjust = 0
        SELECT TOP (1) @Err = N'Enter an approval amount greater than zero for ' + HeadName + N'.'
        FROM @L WHERE ISNULL(Amount, 0) <= 0;

    IF @Err IS NULL AND @IsAdjust = 1
        SELECT TOP (1) @Err = N'Enter a valid confirm amount for ' + HeadName + N'.'
        FROM @L WHERE Amount IS NULL OR Amount < 0;

    IF @Err IS NULL
        SELECT TOP (1) @Err = CASE WHEN @IsAdjust = 1
                 THEN N'Select Cash, Bank or Employee for ' + HeadName + N', because its confirm amount differs from the approved amount.'
                 ELSE N'Select Cash, Bank or Employee for ' + HeadName + N'.' END
        FROM @L WHERE Source = N'' AND (@IsAdjust = 0 OR Amount <> Approved);

    IF @Err IS NULL
        SELECT TOP (1) @Err = CASE WHEN NULLIF(Account, N'') IS NULL THEN N'Select an account for ' + HeadName + N'.'
                 ELSE N'Account ' + Account + N' selected for ' + HeadName + N' is not in the Chart of Accounts.' END
        FROM @L WHERE Source <> N'' AND AccCode IS NULL;

    /* ---------- 6. Build the journal ---------- */
    IF @Err IS NULL AND @IsAdjust = 0
    BEGIN
        INSERT INTO @J (AccCode, AccName, Debit, Credit) VALUES (@AdvanceCode, @AdvanceName, @TotalAmount, 0);

        INSERT INTO @J (AccCode, AccName, Debit, Credit)
        SELECT AccCode, MAX(AccName), 0, SUM(Amount) FROM @L
        GROUP BY AccCode
        ORDER BY MIN(CASE Source WHEN N'Cash' THEN 1 WHEN N'Bank' THEN 2 ELSE 3 END), SUM(Amount) DESC;

        SET @CaseText  = N'Advance';
        SET @Narration = N'Recorded advance paid for ' + @ModeText + N' against Job ' + @JobNo;
    END

    IF @Err IS NULL AND @IsAdjust = 1
    BEGIN
        /* expense head -> ledger of this shipment mode, otherwise the same head under another mode */
        DECLARE @H TABLE (HeadID NVARCHAR(50) PRIMARY KEY, HeadName NVARCHAR(200), Amount DECIMAL(18,2), AccCode NVARCHAR(50), Ord INT IDENTITY(1,1));
        INSERT INTO @H (HeadID, HeadName, Amount, AccCode)
        SELECT x.HeadID, x.HeadName, x.Amount,
               (SELECT TOP (1) g.GeneralLedgerCodeNo FROM dbo.Acc_GeneralLedger g
                WHERE g.GeneralLedgerName = x.HeadID
                ORDER BY CASE WHEN g.SubsidiaryLedgerCodeNo = @ExpenseSub THEN 0 ELSE 1 END, g.GeneralLedgerCodeNo)
        FROM (SELECT HeadID, MAX(HeadName) AS HeadName, SUM(Amount) AS Amount FROM @L GROUP BY HeadID) x
        WHERE x.Amount > 0
        ORDER BY x.HeadID;

        SELECT TOP (1) @Err = N'Expense head ' + HeadName + N' (' + HeadID + N') has no ledger in the Chart of Accounts.'
        FROM @H WHERE AccCode IS NULL;

        /* close the advance on the account that actually carries it (older vouchers may have used another head) */
        SELECT TOP (1) @AdvanceCode = vd.AccCode,
                       @AdvanceName = LEFT(COALESCE(LTRIM(RTRIM(g.GeneralLedgerName)), vd.Description), 200)
        FROM dbo.fn_OFR_Voucher(@JobNo, 0) v
        INNER JOIN dbo.Acc_VoucherEntryDetails vd ON vd.VoucherEntryCodeNo = v.VoucherEntryCodeNo
        LEFT JOIN dbo.Acc_GeneralLedger g ON g.GeneralLedgerCodeNo = vd.AccCode
        WHERE vd.DebitAmount > 0
        ORDER BY vd.DebitAmount DESC;

        INSERT INTO @Net (AccCode, AccName, Source, Net)
        SELECT AccCode, MAX(AccName), MAX(Source), SUM(Amount - Approved)
        FROM @L WHERE Amount <> Approved GROUP BY AccCode;

        INSERT INTO @J (AccCode, AccName, Debit, Credit)
        SELECT AccCode, HeadName, Amount, 0 FROM @H ORDER BY AccCode;
        INSERT INTO @J (AccCode, AccName, Debit, Credit)
        SELECT AccCode, AccName, -Net, 0 FROM @Net WHERE Net < 0 ORDER BY AccCode;
        INSERT INTO @J (AccCode, AccName, Debit, Credit) VALUES (@AdvanceCode, @AdvanceName, 0, @TotalApproved);
        INSERT INTO @J (AccCode, AccName, Debit, Credit)
        SELECT AccCode, AccName, 0, Net FROM @Net WHERE Net > 0 ORDER BY AccCode;

        DECLARE @Emp INT = (SELECT COUNT(*) FROM @Net WHERE Net <> 0 AND Source = N'Employee'),
                @Csh INT = (SELECT COUNT(*) FROM @Net WHERE Net <> 0 AND Source <> N'Employee'),
                @Up  INT = (SELECT COUNT(*) FROM @Net WHERE Net > 0),
                @Dn  INT = (SELECT COUNT(*) FROM @Net WHERE Net < 0),
                @Tk  NVARCHAR(40) = N'Tk. ' + CONVERT(NVARCHAR(30), CAST(ABS(@Diff) AS MONEY), 1);

        SET @CaseText = CASE WHEN @Diff = 0 AND @Up = 0 AND @Dn = 0 THEN N'Actual equal to advance'
                             WHEN @Diff > 0 THEN N'Actual exceeds advance'
                             WHEN @Diff < 0 THEN N'Actual less than advance'
                             ELSE N'Line differences, total equal' END;

        SET @Suffix = CASE
            WHEN @Up = 0 AND @Dn = 0 THEN N''
            WHEN @Diff = 0 THEN N' with line-wise differences settled through ' + CASE WHEN @Emp > 0 AND @Csh > 0 THEN N'employees and cash/bank' WHEN @Emp > 0 THEN N'employees' ELSE N'cash/bank' END
            WHEN @Up > 0 AND @Dn > 0 THEN CASE WHEN @Diff > 0 THEN N' and net excess expenses of ' + @Tk + N' over advance' ELSE N' and net unspent advance of ' + @Tk END
                 + N' settled with ' + CASE WHEN @Emp > 0 AND @Csh > 0 THEN N'employees and cash/bank' WHEN @Emp > 0 THEN N'employees' ELSE N'cash/bank' END
            WHEN @Diff > 0 THEN N' and excess expenses of ' + @Tk + N' over advance ' +
                 CASE WHEN @Emp > 0 AND @Csh > 0 THEN N'settled through employees and cash/bank'
                      WHEN @Emp > 0 THEN N'payable to ' + CASE WHEN @Emp = 1 THEN N'employee' ELSE N'employees' END
                      ELSE N'paid through cash/bank' END
            ELSE N' and unspent advance of ' + @Tk + N' ' +
                 CASE WHEN @Emp > 0 AND @Csh > 0 THEN N'settled through employees and cash/bank'
                      WHEN @Emp > 0 THEN N'refundable by ' + CASE WHEN @Emp = 1 THEN N'employee' ELSE N'employees' END
                      ELSE N'received back through cash/bank' END
            END;

        SET @Narration = N'Being advance adjusted against actual ' + REPLACE(@ModeText, N'Expense', N'expenses') + @Suffix + N', Job ' + @JobNo;
    END

    IF @Err IS NULL
    BEGIN
        SET @Narration = @Narration + CASE WHEN NULLIF(@CustomerName, N'') IS NULL THEN N'' ELSE N', Customer ' + @CustomerName END;
        IF RIGHT(@Narration, 1) <> N'.' SET @Narration = @Narration + N'.';

        SELECT @Dr = ISNULL(SUM(Debit), 0), @Cr = ISNULL(SUM(Credit), 0) FROM @J;
        IF @Dr <= 0 OR @Dr <> @Cr OR (SELECT COUNT(*) FROM @J) < 2
            SET @Err = N'The journal does not balance. Debit ' + CONVERT(NVARCHAR(30), CAST(@Dr AS MONEY), 1)
                     + N', credit ' + CONVERT(NVARCHAR(30), CAST(@Cr AS MONEY), 1) + N'.';
    END

    /* ---------- 7. Preview or error ---------- */
    IF @PreviewOnly = 1
    BEGIN
        SELECT CAST(CASE WHEN @Err IS NULL THEN 1 ELSE 0 END AS BIT) AS Success, ISNULL(@Err, N'') AS Message,
               ISNULL(@VCode, N'') AS VoucherEntryCodeNo, ISNULL(@VNo, N'') AS VoucherNo, @VoucherDate AS VoucherDate,
               CASE WHEN @Err IS NULL THEN @Narration ELSE N'' END AS Narration, @CaseText AS CaseText,
               @Dr AS TotalDebit, @Cr AS TotalCredit;
        SELECT RowNo AS SN, AccCode, AccName, Debit, Credit FROM @J WHERE @Err IS NULL ORDER BY RowNo;
        RETURN;
    END

    IF @Err IS NOT NULL
    BEGIN
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW 50010, @Err, 1;
    END

    /* ---------- 8. Save and post ---------- */
    DECLARE @User NVARCHAR(50) = ISNULL(NULLIF(@UserName, N''), N'admin'), @Now DATETIME = GETDATE(),
            @HeadSource NVARCHAR(50), @HeadAccount NVARCHAR(50), @Info NVARCHAR(300) = N'';

    BEGIN TRY
        SELECT TOP (1) @HeadSource = Source, @HeadAccount = Account FROM @L WHERE Source <> N'' ORDER BY DetailsID;

        IF @LinesJson IS NOT NULL AND @IsAdjust = 0
        BEGIN
            UPDATE d SET d.ActualAmount = l.Amount, d.DetailsCashBank = l.Source, d.DetailsBankAccount = l.Account, d.ModifyDate = @Now
            FROM dbo.CF_OperationalFundRequisitionDetails d INNER JOIN @L l ON l.DetailsID = d.OFR_DetailsID
            WHERE d.OFRNo = @OFRNo;

            UPDATE dbo.CF_OperationalFundRequisitionEntry
            SET CashBank = @HeadSource, BankAccount = @HeadAccount,
                ApprovedUser       = ISNULL(NULLIF(ApprovedUser, N''), @User),
                ApprovedDate       = CASE WHEN NULLIF(ApprovedUser, N'') IS NULL OR ApprovedDate IS NULL THEN @Now ELSE ApprovedDate END,
                ApprovedModifyDate = CASE WHEN NULLIF(ApprovedUser, N'') IS NULL THEN ApprovedModifyDate ELSE @Now END
            WHERE OFRNo = @OFRNo;
        END

        IF @LinesJson IS NOT NULL AND @IsAdjust = 1
        BEGIN
            UPDATE d SET d.AdjustApprovalAmount = l.Amount, d.DifferentAmount2 = l.Amount - l.Approved,
                         d.AdjustDetailsCashBank = l.Source, d.AdjustDetailsBankAccount = l.Account,
                         d.AdjustUser = ISNULL(NULLIF(d.AdjustUser, N''), @User), d.ModifyDate = @Now
            FROM dbo.CF_OperationalFundRequisitionDetails d INNER JOIN @L l ON l.DetailsID = d.OFR_DetailsID
            WHERE d.OFRNo = @OFRNo;

            UPDATE dbo.CF_OperationalFundRequisitionEntry
            SET CashBank2 = ISNULL(@HeadSource, N''), BankAccount2 = ISNULL(@HeadAccount, N''),
                BillAdjustApprovalUser      = ISNULL(NULLIF(BillAdjustApprovalUser, N''), @User),
                BillAdjustApproveDate       = CASE WHEN NULLIF(BillAdjustApprovalUser, N'') IS NULL OR BillAdjustApproveDate IS NULL THEN @Now ELSE BillAdjustApproveDate END,
                BillAdjustApproveModifyDate = CASE WHEN NULLIF(BillAdjustApprovalUser, N'') IS NULL THEN BillAdjustApproveModifyDate ELSE @Now END
            WHERE OFRNo = @OFRNo;
        END

        IF @LinesJson IS NOT NULL
            DELETE FROM dbo.CF_OperationalFundRequisitionDetailsTemp WHERE LUser = @User AND OFRNo = @OFRNo;

        SELECT TOP (1) @BranchCode = NULLIF(BranchCode, N'') FROM dbo.HRM_Employee WHERE EmployeeID = @EmployeeID;
        SET @BranchCode = ISNULL(@BranchCode, N'02');

        IF @VCode IS NULL
        BEGIN
            /* Next numbers: index seek on the fixed-width prefix, range-locked until commit */
            DECLARE @YY NCHAR(2) = RIGHT(CONVERT(NCHAR(4), YEAR(@VoucherDate)), 2), @YYYY NCHAR(4) = CONVERT(NCHAR(4), YEAR(@VoucherDate)), @Last NVARCHAR(50);

            EXEC @LockRc = sp_getapplock @Resource = N'OFR_VOUCHER_NUMBER', @LockMode = 'Exclusive', @LockOwner = 'Transaction', @LockTimeout = 15000;
            IF @LockRc < 0 THROW 50010, N'The voucher number is in use. Try again.', 1;

            SELECT @Last = MAX(VoucherNo) FROM dbo.Acc_VoucherEntry WITH (UPDLOCK, HOLDLOCK)
            WHERE VoucherNo LIKE N'JV[_]' + @YY + N'[_][0-9][0-9][0-9][0-9][0-9][0-9]';
            SET @VNo = N'JV_' + @YY + N'_' + RIGHT(N'000000' + CONVERT(NVARCHAR(10), ISNULL(CONVERT(INT, RIGHT(@Last, 6)), 0) + 1), 6);

            SET @Last = NULL;
            SELECT @Last = MAX(VoucherEntryCodeNo) FROM dbo.Acc_VoucherEntry WITH (UPDLOCK, HOLDLOCK)
            WHERE VoucherEntryCodeNo LIKE N'VCH-' + @YYYY + N'-[0-9][0-9][0-9][0-9][0-9][0-9]';
            SET @VCode = N'VCH-' + @YYYY + N'-' + RIGHT(N'000000' + CONVERT(NVARCHAR(10), ISNULL(CONVERT(INT, RIGHT(@Last, 6)), 0) + 1), 6);

            INSERT INTO dbo.Acc_VoucherEntry
                (VoucherEntryCodeNo, CostCenterCodeNo, FinancialYear, PeriodCodeNo, VoucherType_Code, VoucherDate, VoucherNo,
                 Narration, LUser, LDate, LIP, LMAC, CompanyCode, UserInfoEmployeeID, Main_CompanyCode, BranchCode,
                 DivisionCode, InvoiceNo, IsApproved, ApprovedBy, IsActive)
            VALUES
                (@VCode, N'', @YYYY, @Period, N'5', @VoucherDate, @VNo,
                 @Narration, @User, @Now, ISNULL(@LIP, N''), ISNULL(@LMAC, N''), N'001', @EmployeeID, N'001', @BranchCode,
                 N'', @JobNo, N'', NULL, N'Y');
            SET @VAutoId = SCOPE_IDENTITY();
        END
        ELSE
        BEGIN
            DELETE FROM dbo.Acc_VoucherEntryDetails WHERE VoucherEntryCodeNo = @VCode;
            UPDATE dbo.Acc_VoucherEntry
            SET VoucherDate = @VoucherDate, FinancialYear = CONVERT(NVARCHAR(4), YEAR(@VoucherDate)), PeriodCodeNo = @Period,
                Narration = @Narration, BranchCode = @BranchCode, UserInfoEmployeeID = ISNULL(@EmployeeID, UserInfoEmployeeID),
                IsApproved = N'', ApprovedBy = NULL, ApprovedDate = NULL, IsActive = N'Y', ModifyDate = @Now
            WHERE autoId = @VAutoId;
            IF @OldApproved = N'Y' SET @Info = N' It was already approved in accounts, so it needs voucher approval again.';
        END

        INSERT INTO dbo.Acc_VoucherEntryDetails
            (VoucherEntryDetailsCodeNo, VoucherEntryCodeNo, AccCode, TrType, Description, DebitAmount, CreditAmount,
             ChequeNo, ChequeDate, BankName, Branch, LUser, LDate, LIP, LMAC, VoucherEntryAutoID, IsActive)
        SELECT @VCode + N'-' + RIGHT(N'000' + CONVERT(NVARCHAR(5), RowNo), 3), @VCode, AccCode,
               CASE WHEN Debit > 0 THEN N'Dr' ELSE N'Cr' END, AccName, Debit, Credit,
               N'', '19000101', N'', N'', @User, @Now, ISNULL(@LIP, N''), ISNULL(@LMAC, N''), @VAutoId, N'Y'
        FROM @J ORDER BY RowNo;

        /* the advance changed after the adjustment was posted: post the adjustment again so the job still closes */
        IF @IsAdjust = 0 AND @AdjustApprover IS NOT NULL
        BEGIN
            EXEC dbo.usp_OFR_ApproveAndPost @Screen = N'ADJUST', @OFRNo = @OFRNo, @UserName = @User, @LIP = @LIP, @LMAC = @LMAC, @Silent = 1;
            SET @Info = @Info + N' The adjust voucher of this job was updated too.';
        END

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH

    IF @Silent = 0
    BEGIN
        SELECT CAST(1 AS BIT) AS Success, N'Approved. Journal voucher ' + @VNo + N' posted.' + @Info AS Message,
               @VCode AS VoucherEntryCodeNo, @VNo AS VoucherNo, @VoucherDate AS VoucherDate,
               @Narration AS Narration, @CaseText AS CaseText, @Dr AS TotalDebit, @Cr AS TotalCredit;
        SELECT RowNo AS SN, AccCode, AccName, Debit, Credit FROM @J ORDER BY RowNo;
    END
END
GO
