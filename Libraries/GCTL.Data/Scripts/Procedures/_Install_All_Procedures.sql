/* All functions, views and procedures of this delivery in the right order. Run on the 2026 database.
   The same objects are also in their own files. Safe to run multiple times. */

PRINT 'fn_Acc_PostedVoucher';
GO
/* fn_Acc_PostedVoucher
   The ONE rule for "which vouchers count in the accounts".
   Every ledger, financial statement and dashboard reads vouchers through this function,
   so they always agree with each other.
   Posted = approved in accounts (Y, 1, Approved, Posted) and not deleted.
   @Company / @Branch: '', '0' or 'All' means all. Codes match with or without leading zeros. */
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER FUNCTION [dbo].[fn_Acc_PostedVoucher] (@Company NVARCHAR(50), @Branch NVARCHAR(50))
RETURNS TABLE
AS
RETURN
(
    SELECT v.autoId, v.VoucherEntryCodeNo, v.VoucherNo, v.VoucherDate, v.VoucherType_Code, v.InvoiceNo, v.Narration
    FROM dbo.Acc_VoucherEntry v
    CROSS JOIN (SELECT CASE WHEN @Company IS NULL OR @Company IN (N'', N'0', N'All') THEN N'' ELSE SUBSTRING(@Company, PATINDEX(N'%[^0]%', @Company + N'x'), 50) END AS Co,
                       CASE WHEN @Branch  IS NULL OR @Branch  IN (N'', N'0', N'All') THEN N'' ELSE SUBSTRING(@Branch,  PATINDEX(N'%[^0]%', @Branch  + N'x'), 50) END AS Br) p
    WHERE v.IsApproved IN (N'Y', N'1', N'Approved', N'Posted')
      AND (v.IsActive IS NULL OR v.IsActive NOT IN (N'0', N'N'))
      AND (p.Co = N'' OR v.Main_CompanyCode IN (p.Co, N'0' + p.Co, N'00' + p.Co) OR v.CompanyCode IN (p.Co, N'0' + p.Co, N'00' + p.Co))
      AND (p.Br = N'' OR v.BranchCode IN (p.Br, N'0' + p.Br, N'00' + p.Br))
);
GO

PRINT 'vw_Acc_Account';
GO
/* vw_Acc_Account
   Chart of Accounts with readable names, one row per ledger account.
   A ledger can be stored as a customer ID, bank account number or expense head ID;
   this view shows "Name (ID)". TOP (1) lookups: a duplicate master row can never double an amount. */
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER VIEW [dbo].[vw_Acc_Account]
AS
SELECT g.GeneralLedgerCodeNo AS AccCode,
       CAST(COALESCE(CASE WHEN g.SubsidiaryLedgerCodeNo = N'20301000001' THEN N'Customer Advance - ' ELSE N'' END + LEFT(c.CustomerName, 180) + N' (' + c.CustomerID + N')',
                     b.AccountName + N' (' + b.AccountNO + N')',
                     e.ExpenseHead + N' (' + e.ExpenseHeadID + N')',
                     s.SupplierName + N' (' + s.SupplierId + N')',
                     NULLIF(LTRIM(RTRIM(g.GeneralLedgerName)), N''), g.GeneralLedgerCodeNo) AS NVARCHAR(320)) AS AccName,
       k.KeyId,
       g.GroupLedgerCodeNo AS GroupCode, ISNULL(gr.GroupLedgerName, N'Group ' + g.GroupLedgerCodeNo) AS GroupName,
       g.ControlLedgerCodeNo AS ControlCode, ISNULL(ct.ControlLedgerName, N'Control ' + g.ControlLedgerCodeNo) AS ControlName,
       g.SubControlLedgerCodeNo AS SubCode, ISNULL(sc.SubControlLedgerName, N'Sub-Control ' + g.SubControlLedgerCodeNo) AS SubName,
       g.SubsidiaryLedgerCodeNo AS SubSubCode, ISNULL(ss.SubsidiaryLedgerName, N'Subsidiary ' + g.SubsidiaryLedgerCodeNo) AS SubSubName,
       g.IsActive
FROM dbo.Acc_GeneralLedger g
CROSS APPLY (SELECT CASE WHEN g.GeneralLedgerName LIKE N'%(%)'
                         THEN SUBSTRING(g.GeneralLedgerName, LEN(g.GeneralLedgerName) - CHARINDEX(N'(', REVERSE(g.GeneralLedgerName)) + 2, CHARINDEX(N'(', REVERSE(g.GeneralLedgerName)) - 2)
                         ELSE LTRIM(RTRIM(g.GeneralLedgerName)) END AS KeyId) k
OUTER APPLY (SELECT TOP (1) i.CustomerID, i.CustomerName FROM dbo.Sales_Customer i WHERE i.CustomerID = k.KeyId AND NULLIF(i.CustomerName, N'') IS NOT NULL) c
OUTER APPLY (SELECT TOP (1) i.AccountName, i.AccountNO FROM dbo.Core_BankAccountInformation i WHERE i.AccountNO = k.KeyId AND g.SubControlLedgerCodeNo = N'102004' ORDER BY i.autoId) b
OUTER APPLY (SELECT TOP (1) i.ExpenseHead, i.ExpenseHeadID FROM dbo.CF_Def_ExpenseHead i WHERE i.ExpenseHeadID = k.KeyId AND g.GroupLedgerCodeNo LIKE N'3%' ORDER BY i.TC) e
OUTER APPLY (SELECT TOP (1) i.SupplierName, i.SupplierId FROM dbo.Sales_Def_Supplier i WHERE i.SupplierId = k.KeyId AND g.GroupLedgerCodeNo LIKE N'2%' ORDER BY i.TC) s
LEFT JOIN dbo.Acc_GroupLedger gr ON gr.GroupLedgerCodeNo = g.GroupLedgerCodeNo
LEFT JOIN dbo.Acc_ControlLedger ct ON ct.ControlLedgerCodeNo = g.ControlLedgerCodeNo
LEFT JOIN dbo.Acc_SubControlLedger sc ON sc.SubControlLedgerCodeNo = g.SubControlLedgerCodeNo
LEFT JOIN dbo.Acc_SubsidiaryLedger ss ON ss.SubsidiaryLedgerCodeNo = g.SubsidiaryLedgerCodeNo;
GO

PRINT 'fn_Acc_Balance';
GO
/* fn_Acc_Balance
   Opening balance and period movement of every account. Base of Trial Balance, Income Statement,
   Balance Sheet, Cash Flow and all four Accounts tabs of the dashboard.
   OpNet = opening balances + all posted vouchers before @FromDate (debit +, credit -)
   PerDr / PerCr = posted vouchers from @FromDate to @ToDate, both days included */
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER FUNCTION [dbo].[fn_Acc_Balance] (@Company NVARCHAR(50), @Branch NVARCHAR(50), @FromDate DATE, @ToDate DATE)
RETURNS TABLE
AS
RETURN
(
    SELECT x.AccCode, SUM(x.Op) AS OpNet, SUM(x.Dr) AS PerDr, SUM(x.Cr) AS PerCr
    FROM (
        SELECT LTRIM(RTRIM(COALESCE(NULLIF(o.GeneralLedgerCodeNo, N''), o.SubSusidiaryLedgerCodeNo))) AS AccCode,
               CASE WHEN o.TrType LIKE N'C%' THEN -ISNULL(o.OpeningBalance, 0) ELSE ISNULL(o.OpeningBalance, 0) END AS Op,
               CAST(0 AS DECIMAL(18,2)) AS Dr, CAST(0 AS DECIMAL(18,2)) AS Cr
        FROM dbo.Acc_Company_Opening_Balance o
        CROSS JOIN (SELECT CASE WHEN @Company IS NULL OR @Company IN (N'', N'0', N'All') THEN N'' ELSE SUBSTRING(@Company, PATINDEX(N'%[^0]%', @Company + N'x'), 50) END AS Co,
                           CASE WHEN @Branch  IS NULL OR @Branch  IN (N'', N'0', N'All') THEN N'' ELSE SUBSTRING(@Branch,  PATINDEX(N'%[^0]%', @Branch  + N'x'), 50) END AS Br) p
        WHERE o.DeletedAt IS NULL
          AND (p.Co = N'' OR o.Main_CompanyCode IN (p.Co, N'0' + p.Co, N'00' + p.Co) OR o.CompanyCode IN (p.Co, N'0' + p.Co, N'00' + p.Co))
          AND (p.Br = N'' OR o.BranchCode IN (p.Br, N'0' + p.Br, N'00' + p.Br))

        UNION ALL

        SELECT LTRIM(RTRIM(d.AccCode)),
               CASE WHEN v.VoucherDate <  @FromDate THEN ISNULL(d.DebitAmount, 0) - ISNULL(d.CreditAmount, 0) ELSE 0 END,
               CASE WHEN v.VoucherDate >= @FromDate THEN ISNULL(d.DebitAmount, 0)  ELSE 0 END,
               CASE WHEN v.VoucherDate >= @FromDate THEN ISNULL(d.CreditAmount, 0) ELSE 0 END
        FROM dbo.fn_Acc_PostedVoucher(@Company, @Branch) v
        INNER JOIN dbo.Acc_VoucherEntryDetails d ON d.VoucherEntryCodeNo = v.VoucherEntryCodeNo
        WHERE v.VoucherDate < DATEADD(DAY, 1, @ToDate)
          AND (d.IsActive IS NULL OR d.IsActive NOT IN (N'0', N'N'))
    ) x
    WHERE x.AccCode IS NOT NULL AND x.AccCode <> N''
    GROUP BY x.AccCode
);
GO

PRINT 'fn_Acc_SourceVoucher';
GO
/* fn_Acc_SourceVoucher
   Returns the one journal voucher of a bill or a payment receipt.
   @Source = 'BILL' (BillNo) or 'PAYMENT' (PaymentReceiveID). Shared by posting, grids and reports.
   Bills posted by the older versions are recognised by their revenue line, so they are never posted twice. */
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER FUNCTION [dbo].[fn_Acc_SourceVoucher] (@Source NVARCHAR(10), @No NVARCHAR(50))
RETURNS TABLE
AS
RETURN
(
    SELECT TOP (1) x.*,
           CASE WHEN x.IsApproved IN (N'Y', N'1', N'Approved', N'Posted') THEN N'Approved' ELSE N'Pending' END AS Status
    FROM (
        SELECT v.autoId, v.VoucherEntryCodeNo, v.VoucherNo, v.VoucherDate, v.Narration, v.IsApproved, v.ApprovedBy, v.LUser,
               v.Main_CompanyCode, v.CompanyCode, v.VoucherType_Code, 0 AS Rnk
        FROM dbo.Acc_VoucherEntry v
        WHERE @Source = N'PAYMENT' AND v.Reference = @No AND v.VoucherType_Code IN (N'1', N'3')
          AND (v.IsActive IS NULL OR v.IsActive <> N'0')

        UNION ALL

        SELECT v.autoId, v.VoucherEntryCodeNo, v.VoucherNo, v.VoucherDate, v.Narration, v.IsApproved, v.ApprovedBy, v.LUser,
               v.Main_CompanyCode, v.CompanyCode, v.VoucherType_Code,
               CASE WHEN v.PeriodCodeNo IN (N'Bill Entry', N'From Bill Entry') THEN 0 ELSE 1 END
        FROM dbo.Acc_VoucherEntry v
        WHERE @Source = N'BILL' AND v.InvoiceNo = @No
          AND (v.IsActive IS NULL OR v.IsActive <> N'0')
          AND (v.PeriodCodeNo IN (N'Bill Entry', N'From Bill Entry')
               OR (v.PeriodCodeNo NOT IN (N'Requisition Approval', N'Requisition Entry', N'Requisition', N'Adjust Approval', N'Bill Adjust', N'Adjust Entry') AND v.PeriodCodeNo NOT LIKE N'Adjusted Bill%'
                   AND EXISTS (SELECT 1 FROM dbo.Acc_VoucherEntryDetails d WHERE d.VoucherEntryCodeNo = v.VoucherEntryCodeNo AND d.AccCode LIKE N'401%' AND d.CreditAmount > 0)))
    ) x
    ORDER BY x.Rnk, x.autoId DESC
);
GO

PRINT 'usp_Acc_SaveVoucher';
GO
/* usp_Acc_SaveVoucher
   Writes one balanced voucher (header and lines). Called by Bill Entry and Payment Receive inside their transaction.
   @VoucherCode empty = new voucher with the next number; otherwise the same voucher is rewritten and keeps its number.
   @LinesJson = [{"code":"","name":"","dr":0,"cr":0}] */
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE [dbo].[usp_Acc_SaveVoucher]
    @VoucherCode NVARCHAR(50) OUTPUT,
    @VoucherNo   NVARCHAR(50) OUTPUT,
    @TypeCode    NVARCHAR(50),              -- 1 BRV, 3 CRV, 5 JV
    @Period      NVARCHAR(50),
    @VoucherDate DATE,
    @Narration   NVARCHAR(MAX),
    @InvoiceNo   NVARCHAR(50),
    @Reference   NVARCHAR(50),
    @BranchCode  NVARCHAR(50),
    @CompanyCode NVARCHAR(50),
    @EmployeeID  NVARCHAR(50),
    @User        NVARCHAR(50),
    @LIP         NVARCHAR(50),
    @LMAC        NVARCHAR(50),
    @LinesJson   NVARCHAR(MAX)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @Now DATETIME = GETDATE(), @AutoId NUMERIC(18,0), @YYYY NCHAR(4) = CONVERT(NCHAR(4), YEAR(@VoucherDate)),
            @Prefix NVARCHAR(20), @Last NVARCHAR(50), @Lock INT, @Msg NVARCHAR(300), @Dr DECIMAL(18,2), @Cr DECIMAL(18,2), @Bad NVARCHAR(50);

    DECLARE @Line TABLE (RowNo INT PRIMARY KEY, AccCode NVARCHAR(50), AccName NVARCHAR(400), Dr DECIMAL(18,2), Cr DECIMAL(18,2));
    INSERT INTO @Line (RowNo, AccCode, AccName, Dr, Cr)
    SELECT CAST(j.[key] AS INT) + 1, JSON_VALUE(j.value, '$.code'), JSON_VALUE(j.value, '$.name'),
           CAST(JSON_VALUE(j.value, '$.dr') AS DECIMAL(18,2)), CAST(JSON_VALUE(j.value, '$.cr') AS DECIMAL(18,2))
    FROM OPENJSON(@LinesJson) j;

    /* last safety check: balanced, and every account exists */
    SELECT @Dr = SUM(Dr), @Cr = SUM(Cr) FROM @Line;
    IF @Dr IS NULL OR @Dr <= 0 OR @Dr <> @Cr THROW 50010, N'The voucher does not balance. Nothing was saved.', 1;
    SELECT TOP (1) @Bad = l.AccCode FROM @Line l WHERE NOT EXISTS (SELECT 1 FROM dbo.Acc_GeneralLedger g WHERE g.GeneralLedgerCodeNo = l.AccCode);
    IF @Bad IS NOT NULL
    BEGIN
        SET @Msg = N'Account ' + @Bad + N' is not in the Chart of Accounts.';
        THROW 50010, @Msg, 1;
    END

    IF NULLIF(@VoucherCode, N'') IS NULL
    BEGIN
        /* number format of each type as already used: JV_26_016657, BRV-2026-000001, CRV-2026-000001 */
        SELECT TOP (1) @Prefix = NULLIF(LTRIM(RTRIM(prefix)), N'') FROM dbo.Acc_VoucherType WHERE VoucherType_Code = @TypeCode ORDER BY autoId;
        SET @Prefix = COALESCE(@Prefix, CASE @TypeCode WHEN N'1' THEN N'BRV' WHEN N'3' THEN N'CRV' ELSE N'JV' END);
        SET @Prefix = CASE WHEN @TypeCode = N'5' THEN N'JV_' + RIGHT(@YYYY, 2) + N'_' ELSE @Prefix + N'-' + @YYYY + N'-' END;

        /* same lock name as the fund requisition screens: numbers are given one at a time */
        EXEC @Lock = sp_getapplock @Resource = N'OFR_VOUCHER_NUMBER', @LockMode = 'Exclusive', @LockOwner = 'Transaction', @LockTimeout = 15000;
        IF @Lock < 0 THROW 50010, N'The voucher number is in use. Try again.', 1;

        SELECT @Last = MAX(VoucherNo) FROM dbo.Acc_VoucherEntry WITH (UPDLOCK, HOLDLOCK)
        WHERE VoucherNo LIKE REPLACE(@Prefix, N'_', N'[_]') + N'[0-9][0-9][0-9][0-9][0-9][0-9]';
        SET @VoucherNo = @Prefix + RIGHT(N'000000' + CONVERT(NVARCHAR(10), ISNULL(CONVERT(INT, RIGHT(@Last, 6)), 0) + 1), 6);

        SET @Last = NULL;
        SELECT @Last = MAX(VoucherEntryCodeNo) FROM dbo.Acc_VoucherEntry WITH (UPDLOCK, HOLDLOCK)
        WHERE VoucherEntryCodeNo LIKE N'VCH-' + @YYYY + N'-[0-9][0-9][0-9][0-9][0-9][0-9]';
        SET @VoucherCode = N'VCH-' + @YYYY + N'-' + RIGHT(N'000000' + CONVERT(NVARCHAR(10), ISNULL(CONVERT(INT, RIGHT(@Last, 6)), 0) + 1), 6);

        INSERT INTO dbo.Acc_VoucherEntry
            (VoucherEntryCodeNo, CostCenterCodeNo, FinancialYear, PeriodCodeNo, VoucherType_Code, VoucherDate, VoucherNo, Narration,
             LUser, LDate, LIP, LMAC, CompanyCode, UserInfoEmployeeID, Main_CompanyCode, BranchCode, DivisionCode, InvoiceNo, Reference, IsApproved, IsActive)
        VALUES
            (@VoucherCode, N'', @YYYY, @Period, @TypeCode, @VoucherDate, @VoucherNo, @Narration,
             @User, @Now, @LIP, @LMAC, @CompanyCode, @EmployeeID, @CompanyCode, @BranchCode, N'', @InvoiceNo, @Reference, N'', N'Y');
        SET @AutoId = SCOPE_IDENTITY();
    END
    ELSE
    BEGIN
        SELECT @AutoId = autoId, @VoucherNo = VoucherNo FROM dbo.Acc_VoucherEntry WHERE VoucherEntryCodeNo = @VoucherCode;
        DELETE FROM dbo.Acc_VoucherEntryDetails WHERE VoucherEntryCodeNo = @VoucherCode;
        UPDATE dbo.Acc_VoucherEntry
        SET VoucherType_Code = @TypeCode, VoucherDate = @VoucherDate, FinancialYear = @YYYY, PeriodCodeNo = @Period, Narration = @Narration,
            InvoiceNo = @InvoiceNo, Reference = @Reference, IsApproved = N'', ApprovedBy = NULL, ApprovedDate = NULL, IsActive = N'Y', ModifyDate = @Now
        WHERE autoId = @AutoId;
    END

    INSERT INTO dbo.Acc_VoucherEntryDetails
        (VoucherEntryDetailsCodeNo, VoucherEntryCodeNo, AccCode, TrType, Description, DebitAmount, CreditAmount,
         ChequeNo, ChequeDate, BankName, Branch, LUser, LDate, LIP, LMAC, VoucherEntryAutoID, IsActive)
    SELECT @VoucherCode + N'-' + RIGHT(N'000' + CONVERT(NVARCHAR(5), RowNo), 3), @VoucherCode, AccCode, CASE WHEN Dr > 0 THEN N'Dr' ELSE N'Cr' END,
           LEFT(AccName, 200), Dr, Cr, N'', '19000101', N'', N'', @User, @Now, @LIP, @LMAC, @AutoId, N'Y'
    FROM @Line ORDER BY RowNo;
END
GO

PRINT 'fn_OFR_Voucher';
GO
/* fn_OFR_Voucher
   Returns the one journal voucher of a job for a screen: @IsAdjust = 0 advance, 1 adjustment.
   Shared by posting, grid and report so all three always agree.
   Vouchers from the old system are recognised by their narration. */
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER FUNCTION [dbo].[fn_OFR_Voucher] (@JobNo NVARCHAR(50), @IsAdjust BIT)
RETURNS TABLE
AS
RETURN
(
    SELECT TOP (1) v.autoId, v.VoucherEntryCodeNo, v.VoucherNo, v.VoucherDate, v.Narration,
           v.IsApproved, v.ApprovedBy, v.ApprovedDate, v.LUser, v.UserInfoEmployeeID,
           v.Main_CompanyCode, v.CompanyCode, v.BranchCode, v.VoucherType_Code
    FROM dbo.Acc_VoucherEntry v
    WHERE v.InvoiceNo = @JobNo
      AND ISNULL(v.IsActive, N'Y') <> N'0'
      AND ( (@IsAdjust = 0 AND (v.PeriodCodeNo IN (N'Requisition Approval', N'Requisition Entry', N'Requisition')
                             OR v.Narration LIKE N'Recorded paid for Advance%'))
         OR (@IsAdjust = 1 AND (v.PeriodCodeNo IN (N'Adjust Approval', N'Bill Adjust', N'Adjust Entry')
                             OR v.Narration LIKE N'Paid From Bank/Cash for Expenses%')) )
    ORDER BY CASE WHEN v.PeriodCodeNo IN (N'Requisition Approval', N'Requisition Entry', N'Requisition',
                                          N'Adjust Approval', N'Bill Adjust', N'Adjust Entry') THEN 0 ELSE 1 END, v.autoId DESC
);
GO

PRINT 'usp_OFR_ApproveAndPost';
GO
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

PRINT 'usp_OFR_GetGrid';
GO
/* =====================================================================================
   usp_OFR_GetGrid
   One pagination procedure for every grid of both interfaces.
     @Screen = 'APPROVAL' | 'ADJUST'
     @Grid   = 'PENDING'  (top grid)  | 'APPROVED' (bottom grid, with its journal voucher)
   Result set 1: TotalCount (filters only), FilteredCount (filters + search)
   Result set 2: the rows of the requested page
   How it stays fast on big tables: only the keys of the page are searched, sorted and paged;
   names and vouchers are joined afterwards for those few rows. @PageSize = -1 returns all.
   Safe to run multiple times.
   ===================================================================================== */
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE [dbo].[usp_OFR_GetGrid]
    @Screen        NVARCHAR(10),
    @Grid          NVARCHAR(10),
    @PageNumber    INT           = 1,
    @PageSize      INT           = 10,
    @SearchTerm    NVARCHAR(200) = NULL,
    @SortColumn    NVARCHAR(50)  = NULL,
    @SortOrder     NVARCHAR(4)   = N'desc',
    @CustomerIds   NVARCHAR(MAX) = NULL,   -- comma separated
    @ModeIds       NVARCHAR(MAX) = NULL,
    @BranchIds     NVARCHAR(MAX) = NULL,
    @PortIds       NVARCHAR(MAX) = NULL,
    @JobStatuses   NVARCHAR(MAX) = NULL,
    @DateFrom      DATE          = NULL,
    @DateTo        DATE          = NULL,
    @OFRNo         NVARCHAR(50)  = NULL    -- edit mode: only this requisition
AS
BEGIN
    SET NOCOUNT ON;

    SET @SearchTerm  = NULLIF(LTRIM(RTRIM(@SearchTerm)), N'');
    SET @OFRNo       = NULLIF(LTRIM(RTRIM(@OFRNo)), N'');
    SET @CustomerIds = NULLIF(LTRIM(RTRIM(@CustomerIds)), N'');
    SET @ModeIds     = NULLIF(LTRIM(RTRIM(@ModeIds)), N'');
    SET @BranchIds   = NULLIF(LTRIM(RTRIM(@BranchIds)), N'');
    SET @PortIds     = NULLIF(LTRIM(RTRIM(@PortIds)), N'');
    SET @JobStatuses = NULLIF(LTRIM(RTRIM(@JobStatuses)), N'');
    IF ISNULL(@PageNumber, 0) < 1 SET @PageNumber = 1;
    IF @PageSize IS NULL OR @PageSize = 0 SET @PageSize = 10;

    DECLARE @IsAdjust BIT = CASE WHEN @Screen = N'ADJUST' THEN 1 ELSE 0 END,
            @Where NVARCHAR(MAX), @Search NVARCHAR(MAX) = N'', @Join NVARCHAR(MAX) = N'', @Order NVARCHAR(400),
            @Dir NVARCHAR(5) = CASE WHEN LOWER(@SortOrder) = N'asc' THEN N' ASC' ELSE N' DESC' END,
            @Sql NVARCHAR(MAX), @Total INT = 0, @Filtered INT = 0,
            @Like NVARCHAR(420), @SearchDate DATE;

    CREATE TABLE #Keys (Seq INT IDENTITY(1,1) PRIMARY KEY, TC NUMERIC(18,0) NOT NULL);
    CREATE TABLE #Cust (CustomerID NVARCHAR(50) COLLATE DATABASE_DEFAULT PRIMARY KEY);
    CREATE TABLE #Mode (ExpenseTypeID NVARCHAR(50) COLLATE DATABASE_DEFAULT PRIMARY KEY);
    CREATE TABLE #VJob (JobNo NVARCHAR(50) COLLATE DATABASE_DEFAULT PRIMARY KEY);

    /* ---------- status of the screen and grid ---------- */
    SET @Where =
        CASE WHEN @OFRNo IS NOT NULL THEN N' e.OFRNo = @OFRNo'
             WHEN @Grid = N'APPROVED' AND @IsAdjust = 0 THEN N' e.ApprovedUser > N'''''
             WHEN @Grid = N'APPROVED'                   THEN N' e.BillAdjustApprovalUser > N'''''
             WHEN @IsAdjust = 0 THEN N' (e.ApprovedUser IS NULL OR e.ApprovedUser = N'''')'
             ELSE N' (e.BillAdjustApprovalUser IS NULL OR e.BillAdjustApprovalUser = N'''')'
                + N' AND EXISTS (SELECT 1 FROM dbo.CF_OperationalFundRequisitionDetails x WHERE x.JobNo = e.JobNo AND x.AdjustUser IS NOT NULL AND x.AdjustUser <> N'''')'
        END;

    /* ---------- filters: only the ones in use are added ---------- */
    IF @OFRNo IS NULL
    BEGIN
        IF @CustomerIds IS NOT NULL SET @Where += N' AND d.CustomerID IN (SELECT LTRIM(RTRIM(value)) FROM STRING_SPLIT(@CustomerIds, N'',''))';
        IF @ModeIds     IS NOT NULL SET @Where += N' AND d.ExpenseTypeID IN (SELECT LTRIM(RTRIM(value)) FROM STRING_SPLIT(@ModeIds, N'',''))';
        IF @BranchIds   IS NOT NULL SET @Where += N' AND d.CompanyCode IN (SELECT LTRIM(RTRIM(value)) FROM STRING_SPLIT(@BranchIds, N'',''))';
        IF @PortIds     IS NOT NULL SET @Where += N' AND d.PortNameId IN (SELECT LTRIM(RTRIM(value)) FROM STRING_SPLIT(@PortIds, N'',''))';
        IF @JobStatuses IS NOT NULL SET @Where += N' AND d.ShipmentStatus IN (SELECT LTRIM(RTRIM(value)) FROM STRING_SPLIT(@JobStatuses, N'',''))';
        IF @DateFrom    IS NOT NULL SET @Where += N' AND d.[Date] >= @DateFrom';
        IF @DateTo      IS NOT NULL SET @Where += N' AND d.[Date] < DATEADD(DAY, 1, @DateTo)';
    END

    /* ---------- search ---------- */
    IF @SearchTerm IS NOT NULL AND @OFRNo IS NULL
    BEGIN
        SET @Like = N'%' + REPLACE(REPLACE(REPLACE(@SearchTerm, N'[', N'[[]'), N'%', N'[%]'), N'_', N'[_]') + N'%';
        SET @SearchDate = COALESCE(TRY_CONVERT(DATE, @SearchTerm, 103), TRY_CONVERT(DATE, @SearchTerm, 23));

        /* small tables are searched once instead of once per requisition */
        INSERT INTO #Cust SELECT CustomerID FROM dbo.Sales_Customer WHERE CustomerName LIKE @Like OR CustomerAddress LIKE @Like;
        INSERT INTO #Mode SELECT ExpenseTypeID FROM dbo.CF_Def_ExpenseType WHERE ExpenseType LIKE @Like;
        IF @Grid = N'APPROVED' AND @SearchTerm LIKE N'JV%'
            INSERT INTO #VJob SELECT DISTINCT TOP (5000) v.InvoiceNo FROM dbo.Acc_VoucherEntry v
            WHERE v.VoucherNo LIKE SUBSTRING(@Like, 2, 420) AND v.InvoiceNo IS NOT NULL AND v.InvoiceNo <> N'';

        SET @Search = N' AND (e.JobNo LIKE @Like OR d.CustomerID IN (SELECT CustomerID FROM #Cust) OR e.ExpenseTypeID IN (SELECT ExpenseTypeID FROM #Mode)'
            + CASE WHEN @Grid = N'APPROVED'
                   THEN N' OR e.OFRNo LIKE @Like OR e.JobNo IN (SELECT JobNo FROM #VJob)'
                      + CASE WHEN @SearchDate IS NULL THEN N'' ELSE N' OR CAST(e.OFRDate AS DATE) = @SearchDate' END
                   ELSE N' OR d.InvoiceNo LIKE @Like OR d.BENo LIKE @Like'
                      + CASE WHEN @SearchDate IS NULL THEN N'' ELSE N' OR CAST(d.[Date] AS DATE) = @SearchDate OR CAST(d.DocReceivedDate AS DATE) = @SearchDate' END
              END + N')';
    END

    /* ---------- sort: white list only ---------- */
    IF LOWER(@SortColumn) IN (N'customername', N'customeraddress', N'billingaddress')
        SET @Join = N' LEFT JOIN dbo.Sales_Customer c ON c.CustomerID = d.CustomerID';
    ELSE IF LOWER(@SortColumn) = N'shipmentmode'
        SET @Join = N' LEFT JOIN dbo.CF_Def_ExpenseType t ON t.ExpenseTypeID = e.ExpenseTypeID';

    SET @Order = CASE LOWER(ISNULL(@SortColumn, N''))
            WHEN N'jobno'           THEN N'e.JobNo'
            WHEN N'jobdate'         THEN N'd.[Date]'
            WHEN N'docreceiveddate' THEN N'd.DocReceivedDate'
            WHEN N'invoice'         THEN N'd.InvoiceNo'
            WHEN N'beno'            THEN N'd.BENo'
            WHEN N'ofrno'           THEN N'e.OFRNo'
            WHEN N'ofrdate'         THEN N'e.OFRDate'
            WHEN N'customername'    THEN N'LEFT(c.CustomerName, 200)'
            WHEN N'customeraddress' THEN N'c.CustomerAddress'
            WHEN N'billingaddress'  THEN N'c.CustomerAddress'
            WHEN N'shipmentmode'    THEN N't.ExpenseType'
            ELSE N'' END;
    SET @Order = CASE WHEN @Order = N'' THEN N'' ELSE @Order + @Dir + N', ' END + N'e.TC' + CASE WHEN @Order = N'' THEN @Dir ELSE N' DESC' END;

    DECLARE @Params NVARCHAR(MAX) = N'@OFRNo NVARCHAR(50), @CustomerIds NVARCHAR(MAX), @ModeIds NVARCHAR(MAX), @BranchIds NVARCHAR(MAX),
        @PortIds NVARCHAR(MAX), @JobStatuses NVARCHAR(MAX), @DateFrom DATE, @DateTo DATE, @Like NVARCHAR(420), @SearchDate DATE,
        @Offset INT, @Fetch INT, @Cnt INT OUTPUT';
    DECLARE @From NVARCHAR(400) = N' FROM dbo.CF_OperationalFundRequisitionEntry e INNER JOIN dbo.Sep_Documentation d ON d.JobNo = e.JobNo';

    /* ---------- counts ---------- */
    SET @Sql = N'SELECT @Cnt = COUNT(*)' + @From + N' WHERE' + @Where + N' OPTION (RECOMPILE);';
    EXEC sp_executesql @Sql, @Params, @OFRNo, @CustomerIds, @ModeIds, @BranchIds, @PortIds, @JobStatuses, @DateFrom, @DateTo, @Like, @SearchDate, 0, 0, @Total OUTPUT;

    SET @Filtered = @Total;
    IF @Search <> N'' AND @Total > 0
    BEGIN
        SET @Sql = N'SELECT @Cnt = COUNT(*)' + @From + N' WHERE' + @Where + @Search + N' OPTION (RECOMPILE);';
        EXEC sp_executesql @Sql, @Params, @OFRNo, @CustomerIds, @ModeIds, @BranchIds, @PortIds, @JobStatuses, @DateFrom, @DateTo, @Like, @SearchDate, 0, 0, @Filtered OUTPUT;
    END

    /* ---------- keys of the page ---------- */
    IF @Filtered > 0
    BEGIN
        IF @PageSize < 0 BEGIN SET @PageNumber = 1; SET @PageSize = @Filtered; END
        ELSE IF CAST(@PageNumber - 1 AS BIGINT) * @PageSize >= @Filtered SET @PageNumber = (@Filtered - 1) / @PageSize + 1;

        DECLARE @Offset INT = (@PageNumber - 1) * @PageSize, @Dummy INT;
        SET @Sql = N'INSERT INTO #Keys (TC) SELECT e.TC' + @From + @Join + N' WHERE' + @Where + @Search
                 + N' ORDER BY ' + @Order + N' OFFSET @Offset ROWS FETCH NEXT @Fetch ROWS ONLY OPTION (RECOMPILE);';
        EXEC sp_executesql @Sql, @Params, @OFRNo, @CustomerIds, @ModeIds, @BranchIds, @PortIds, @JobStatuses, @DateFrom, @DateTo, @Like, @SearchDate, @Offset, @PageSize, @Dummy OUTPUT;
    END

    SELECT @Total AS TotalCount, @Filtered AS FilteredCount;

    /* ---------- the page ---------- */
    IF @Grid = N'APPROVED'
        SELECT e.TC, e.OFRNo, e.OFRDate, e.JobNo, d.CustomerID, c.CustomerName, c.CustomerAddress AS BillingAddress,
               e.ExpenseTypeID AS ShipmentModeID, t.ExpenseType AS ShipmentMode,
               v.VoucherEntryCodeNo, v.VoucherNo, v.VoucherDate, s.TotalDebit AS VoucherAmount,
               CASE WHEN v.VoucherNo IS NULL THEN N'' WHEN v.IsApproved = N'Y' THEN N'Approved' ELSE N'Pending' END AS VoucherStatus
        FROM #Keys k
        INNER JOIN dbo.CF_OperationalFundRequisitionEntry e ON e.TC = k.TC
        INNER JOIN dbo.Sep_Documentation d ON d.JobNo = e.JobNo
        LEFT JOIN dbo.Sales_Customer c ON c.CustomerID = d.CustomerID
        LEFT JOIN dbo.CF_Def_ExpenseType t ON t.ExpenseTypeID = e.ExpenseTypeID
        OUTER APPLY dbo.fn_OFR_Voucher(e.JobNo, @IsAdjust) v
        OUTER APPLY (SELECT SUM(x.DebitAmount) AS TotalDebit FROM dbo.Acc_VoucherEntryDetails x
                     WHERE x.VoucherEntryCodeNo = v.VoucherEntryCodeNo) s
        ORDER BY k.Seq;
    ELSE
        SELECT e.TC, e.JobNo, e.OFRNo, d.[Date] AS JobDate, d.DocReceivedDate, d.CustomerID, c.CustomerName, c.CustomerAddress,
               d.InvoiceNo AS Invoice, d.BENo, d.ExpenseTypeID AS ShipmentModeID, t.ExpenseType AS ShipmentMode,
               d.CompanyCode AS BranchID, d.PortNameId AS PortID, d.ShipmentStatus AS JobStatus
        FROM #Keys k
        INNER JOIN dbo.CF_OperationalFundRequisitionEntry e ON e.TC = k.TC
        INNER JOIN dbo.Sep_Documentation d ON d.JobNo = e.JobNo
        LEFT JOIN dbo.Sales_Customer c ON c.CustomerID = d.CustomerID
        LEFT JOIN dbo.CF_Def_ExpenseType t ON t.ExpenseTypeID = e.ExpenseTypeID
        ORDER BY k.Seq;
END
GO

PRINT 'usp_OFR_GetDetails';
GO
/* =====================================================================================
   usp_OFR_GetDetails
   Loads one job for either interface in a single call.
   Result set 1: header   2: expense lines   3: accounts for the Cash / Bank / Employee lists
   Safe to run multiple times.
   ===================================================================================== */
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE [dbo].[usp_OFR_GetDetails]
    @Screen NVARCHAR(10),
    @OFRNo  NVARCHAR(50) = NULL,
    @JobNo  NVARCHAR(50) = NULL
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @IsAdjust BIT = CASE WHEN @Screen = N'ADJUST' THEN 1 ELSE 0 END;

    IF NULLIF(@OFRNo, N'') IS NULL
        SELECT @OFRNo = OFRNo FROM dbo.CF_OperationalFundRequisitionEntry WHERE JobNo = @JobNo;

    /* 1. header */
    SELECT e.OFRNo, e.JobNo, e.OFRDate, d.CustomerID, c.CustomerName, d.InvoiceNo,
           d.Quntity1 AS Quantity, d.Quntity2 AS Weight, d.LCValue, d.MaterialDescription,
           e.ExpenseTypeID AS ShipmentModeID, t.ExpenseType AS ShipmentMode,
           v.VoucherNo, v.VoucherDate, a.VoucherDate AS AdvanceDate,
           CAST(CASE WHEN @IsAdjust = 1 AND e.BillAdjustApprovalUser > N'' THEN 1
                     WHEN @IsAdjust = 0 AND e.ApprovedUser > N'' THEN 1 ELSE 0 END AS BIT) AS IsApproved
    FROM dbo.CF_OperationalFundRequisitionEntry e
    LEFT JOIN dbo.Sep_Documentation d  ON d.JobNo = e.JobNo
    LEFT JOIN dbo.Sales_Customer c     ON c.CustomerID = d.CustomerID
    LEFT JOIN dbo.CF_Def_ExpenseType t ON t.ExpenseTypeID = e.ExpenseTypeID
    OUTER APPLY dbo.fn_OFR_Voucher(e.JobNo, @IsAdjust) v
    OUTER APPLY dbo.fn_OFR_Voucher(e.JobNo, 0) a
    WHERE e.OFRNo = @OFRNo;

    /* 2. lines */
    DECLARE @Done BIT = (SELECT CASE WHEN BillAdjustApprovalUser > N'' THEN 1 ELSE 0 END
                         FROM dbo.CF_OperationalFundRequisitionEntry WHERE OFRNo = @OFRNo);

    SELECT x.DetailsID, x.SerialNo, x.HeadName, x.IsReceivable, x.ServiceTypeName, x.Remarks,
           x.ReqAmount, x.ApprovedAmount, x.AdjustAmount,
           CASE WHEN @IsAdjust = 1 AND @Done = 1 THEN x.ConfirmAmount ELSE x.AdjustAmount END AS ConfirmAmount,
           CASE WHEN x.Src IN (N'Bank', N'10200400003') THEN N'Bank'
                WHEN x.Src IN (N'Employee', N'10200300004', N'10100100001') THEN N'Employee'
                WHEN x.Src IN (N'Cash', N'10200400001', N'10200400002') THEN N'Cash'
                WHEN @IsAdjust = 1 THEN N'' ELSE N'Cash' END AS CashBank,
           CASE WHEN x.Src IN (N'Bank', N'Employee', N'10200400003', N'10200300004', N'10100100001') THEN ISNULL(x.Acc, N'')
                WHEN x.Src IN (N'Cash', N'10200400001', N'10200400002') OR @IsAdjust = 0
                     THEN CASE WHEN NULLIF(x.Acc, N'') IS NULL OR x.Acc = N'1020040000100001' THEN N'Cash' ELSE x.Acc END
                ELSE N'' END AS BankAccount
    FROM (
        SELECT d.TC, d.OFR_DetailsID AS DetailsID, h.SerialNo, ISNULL(h.ExpenseHead, d.ExpenseHeadID) AS HeadName,
               CASE WHEN UPPER(LTRIM(RTRIM(h.IsReceiptable))) IN (N'Y', N'YES', N'1', N'TRUE') THEN N'Yes' ELSE N'No' END AS IsReceivable,
               ISNULL(s.ServiceTypeName, 'Other') AS ServiceTypeName, d.ExpenseHeadRemarks AS Remarks,
               ISNULL(d.EstimatedAmount, 0) AS ReqAmount,
               COALESCE(NULLIF(d.ActualAmount, 0), d.EstimatedAmount, 0) AS ApprovedAmount,
               COALESCE(NULLIF(d.BillAdjustAmount, 0), NULLIF(d.ActualAmount, 0), d.EstimatedAmount, 0) AS AdjustAmount,
               ISNULL(d.AdjustApprovalAmount, 0) AS ConfirmAmount,
               LTRIM(RTRIM(CASE WHEN @IsAdjust = 1 THEN d.AdjustDetailsCashBank ELSE d.DetailsCashBank END)) AS Src,
               LTRIM(RTRIM(CASE WHEN @IsAdjust = 1 THEN d.AdjustDetailsBankAccount ELSE d.DetailsBankAccount END)) AS Acc
        FROM dbo.CF_OperationalFundRequisitionDetails d
        OUTER APPLY (SELECT TOP (1) i.ExpenseHead, i.SerialNo, i.IsReceiptable FROM dbo.CF_Def_ExpenseHead i WHERE i.ExpenseHeadID = d.ExpenseHeadID) h
        OUTER APPLY (SELECT TOP (1) i.ServiceTypeName FROM dbo.Core_ServiceType i WHERE i.ServiceTypeID = d.ServiceTypeID) s
        WHERE d.OFRNo = @OFRNo
    ) x
    ORDER BY CASE WHEN x.ServiceTypeName LIKE '%Custom%' THEN 1 WHEN x.ServiceTypeName LIKE '%Jetty%' THEN 2
                  WHEN x.ServiceTypeName LIKE '%Transport%' THEN 3 ELSE 4 END, x.ServiceTypeName,
             CASE WHEN x.IsReceivable = N'Yes' THEN 0 ELSE 1 END, ISNULL(TRY_CONVERT(INT, x.SerialNo), 2147483647), x.TC;

    /* 3. accounts: active ones, plus any already saved on this requisition */
    SELECT a.Source, a.Value, a.Text
    FROM (
        SELECT N'Cash' AS Source, CASE WHEN g.GeneralLedgerCodeNo = N'1020040000100001' THEN N'Cash' ELSE g.GeneralLedgerCodeNo END AS Value,
               g.GeneralLedgerName AS Text, g.GeneralLedgerCodeNo AS Code, g.IsActive
        FROM dbo.Acc_GeneralLedger g WHERE g.SubsidiaryLedgerCodeNo IN (N'10200400001', N'10200400002')
        UNION ALL
        SELECT N'Bank', g.GeneralLedgerName, g.GeneralLedgerName + ISNULL(N' - ' + b.AccountName, N''), g.GeneralLedgerCodeNo, g.IsActive
        FROM dbo.Acc_GeneralLedger g
        OUTER APPLY (SELECT TOP (1) i.AccountName FROM dbo.Core_BankAccountInformation i WHERE i.AccountNO = g.GeneralLedgerName) b
        WHERE g.SubsidiaryLedgerCodeNo = N'10200400003'
        UNION ALL
        SELECT N'Employee', g.GeneralLedgerCodeNo, g.GeneralLedgerName, g.GeneralLedgerCodeNo, g.IsActive
        FROM dbo.Acc_GeneralLedger g WHERE g.SubsidiaryLedgerCodeNo = N'10200300004'
    ) a
    WHERE a.IsActive IN ('1', 'Y', 'y')
       OR a.Value = N'Cash'
       OR EXISTS (SELECT 1 FROM dbo.CF_OperationalFundRequisitionDetails d WHERE d.OFRNo = @OFRNo
                  AND (d.DetailsBankAccount = a.Value OR d.AdjustDetailsBankAccount = a.Value))
    ORDER BY a.Source, a.Code;
END
GO

PRINT 'Rpt_proc_OFRVoucherReport';
GO
/* =====================================================================================
   Rpt_proc_OFRVoucherReport
   One report procedure for both interfaces.
     @ReportType = 'VOUCHER'  journal voucher(s): JV view and printable Voucher Report
     @ReportType = 'LEDGER'   job ledger: every advance and employee account the job used
     @Screen     = 'APPROVAL' | 'ADJUST' | 'BOTH'
     @OFRNos     = one requisition, or several separated by commas
   Result set 1: company   2: vouchers   3: voucher lines or ledger lines
   Safe to run multiple times.
   ===================================================================================== */
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE [dbo].[Rpt_proc_OFRVoucherReport]
    @ReportType NVARCHAR(10) = N'VOUCHER',
    @Screen     NVARCHAR(10) = N'BOTH',
    @OFRNos     NVARCHAR(MAX)
AS
BEGIN
    SET NOCOUNT ON;

    CREATE TABLE #V (
        VoucherEntryCodeNo NVARCHAR(50) COLLATE DATABASE_DEFAULT PRIMARY KEY, IsAdjust BIT, OFRNo NVARCHAR(50) COLLATE DATABASE_DEFAULT,
        JobNo NVARCHAR(50) COLLATE DATABASE_DEFAULT, ExpenseTypeID NVARCHAR(50) COLLATE DATABASE_DEFAULT, VoucherNo NVARCHAR(50) COLLATE DATABASE_DEFAULT, VoucherDate DATETIME,
        Narration NVARCHAR(MAX) COLLATE DATABASE_DEFAULT, IsApproved NVARCHAR(50) COLLATE DATABASE_DEFAULT, ApprovedBy NVARCHAR(50) COLLATE DATABASE_DEFAULT,
        LUser NVARCHAR(100) COLLATE DATABASE_DEFAULT, CompanyCode NVARCHAR(50) COLLATE DATABASE_DEFAULT, VoucherType_Code NVARCHAR(50) COLLATE DATABASE_DEFAULT);

    INSERT INTO #V
    SELECT v.VoucherEntryCodeNo, s.IsAdjust, e.OFRNo, e.JobNo, e.ExpenseTypeID, v.VoucherNo, v.VoucherDate, v.Narration,
           v.IsApproved, v.ApprovedBy, LTRIM(RTRIM(v.LUser)), COALESCE(NULLIF(v.Main_CompanyCode, N''), v.CompanyCode), v.VoucherType_Code
    FROM (SELECT DISTINCT LTRIM(RTRIM(value)) AS OFRNo FROM STRING_SPLIT(@OFRNos, N',') WHERE LTRIM(RTRIM(value)) <> N'') i
    INNER JOIN dbo.CF_OperationalFundRequisitionEntry e ON e.OFRNo = i.OFRNo
    CROSS JOIN (SELECT CAST(0 AS BIT) AS IsAdjust UNION ALL SELECT CAST(1 AS BIT)) s
    CROSS APPLY dbo.fn_OFR_Voucher(e.JobNo, s.IsAdjust) v
    WHERE @Screen = N'BOTH' OR @ReportType = N'LEDGER' OR s.IsAdjust = CASE WHEN @Screen = N'ADJUST' THEN 1 ELSE 0 END;

    /* 1. company */
    SELECT TOP (1) c.CompanyName, c.Address1 AS Address, c.Phone1 AS Phone, c.Email
    FROM dbo.Core_Company c
    ORDER BY CASE WHEN c.CompanyCode = (SELECT TOP (1) CompanyCode FROM #V) THEN 0 ELSE 1 END, c.CompanyCode;

    /* 2. vouchers */
    SELECT v.VoucherEntryCodeNo, v.VoucherNo, v.VoucherDate, v.Narration, v.IsAdjust, v.OFRNo, v.JobNo,
           COALESCE(vt.Description, N'Journal Voucher') AS VoucherTypeName,
           c.CustomerName, t.ExpenseType AS ShipmentMode,
           CASE WHEN v.IsApproved = N'Y' THEN N'Approved' ELSE N'Pending approval' END AS Status,
           COALESCE(NULLIF(LTRIM(RTRIM(ISNULL(p.FirstName, N'') + N' ' + ISNULL(p.LastName, N''))), N''), v.LUser) AS PreparedBy,
           CASE WHEN v.IsApproved = N'Y' THEN COALESCE(NULLIF(LTRIM(RTRIM(ISNULL(a.FirstName, N'') + N' ' + ISNULL(a.LastName, N''))), N''), v.ApprovedBy) END AS ApprovedByName,
           s.TotalDebit, s.TotalCredit
    FROM #V v
    LEFT JOIN dbo.Sep_Documentation d ON d.JobNo = v.JobNo
    LEFT JOIN dbo.Sales_Customer c ON c.CustomerID = d.CustomerID
    LEFT JOIN dbo.CF_Def_ExpenseType t ON t.ExpenseTypeID = v.ExpenseTypeID
    OUTER APPLY (SELECT TOP (1) i.Description FROM dbo.Acc_VoucherType i WHERE i.VoucherType_Code = v.VoucherType_Code) vt
    OUTER APPLY (SELECT TOP (1) i.FirstName, i.LastName FROM dbo.Core_UserInfo i WHERE i.username = v.LUser) p
    OUTER APPLY (SELECT TOP (1) i.FirstName, i.LastName FROM dbo.Core_UserInfo i WHERE i.username = v.ApprovedBy) a
    OUTER APPLY (SELECT SUM(i.DebitAmount) AS TotalDebit, SUM(i.CreditAmount) AS TotalCredit
                 FROM dbo.Acc_VoucherEntryDetails i WHERE i.VoucherEntryCodeNo = v.VoucherEntryCodeNo) s
    ORDER BY v.OFRNo, v.IsAdjust;

    /* 3a. voucher lines */
    IF @ReportType = N'VOUCHER'
        SELECT v.VoucherEntryCodeNo, ROW_NUMBER() OVER (PARTITION BY v.VoucherEntryCodeNo ORDER BY CASE WHEN x.DebitAmount > 0 THEN 0 ELSE 1 END, x.autoId) AS SN,
               x.AccCode,
               /* older vouchers carry the head id, e.g. LABOUR BILL (056) */
               CASE WHEN x.AccCode LIKE N'301%' AND RTRIM(x.Description) LIKE N'%([0-9][0-9][0-9])' THEN RTRIM(LEFT(RTRIM(x.Description), LEN(RTRIM(x.Description)) - 5)) ELSE x.Description END AS AccName, ISNULL(x.DebitAmount, 0) AS Debit, ISNULL(x.CreditAmount, 0) AS Credit
        FROM #V v
        INNER JOIN dbo.Acc_VoucherEntryDetails x ON x.VoucherEntryCodeNo = v.VoucherEntryCodeNo
        ORDER BY v.VoucherEntryCodeNo, CASE WHEN x.DebitAmount > 0 THEN 0 ELSE 1 END, x.autoId;     -- debit entries first

    /* 3b. job ledger: advance, employee, cash and bank accounts, with every voucher of the job */
    ELSE
        SELECT q.AccCode, q.AccName, q.VoucherDate, q.VoucherNo, q.Narration, q.CounterHead, q.Debit, q.Credit,
               SUM(q.Debit - q.Credit) OVER (PARTITION BY q.AccCode ORDER BY q.VoucherDate, q.autoId ROWS UNBOUNDED PRECEDING) AS Balance
        FROM (
            SELECT x.AccCode, COALESCE(CASE WHEN x.AccCode LIKE N'10200400003%' THEN NULLIF(x.Description, '') END, LTRIM(RTRIM(g.GeneralLedgerName)), x.Description) AS AccName, v.VoucherDate, v.VoucherNo, v.Narration,
                   ISNULL(x.DebitAmount, 0) AS Debit, ISNULL(x.CreditAmount, 0) AS Credit, x.autoId,
                   o.CounterHead
            FROM (SELECT DISTINCT JobNo FROM #V) j
            INNER JOIN dbo.Acc_VoucherEntry v ON v.InvoiceNo = j.JobNo AND ISNULL(v.IsActive, N'Y') <> N'0'
            INNER JOIN dbo.Acc_VoucherEntryDetails x ON x.VoucherEntryCodeNo = v.VoucherEntryCodeNo
            LEFT JOIN dbo.Acc_GeneralLedger g ON g.GeneralLedgerCodeNo = x.AccCode
            OUTER APPLY (SELECT CASE WHEN COUNT(*) = 1 THEN MAX(y.Description) ELSE N'(as per details)' END AS CounterHead
                         FROM dbo.Acc_VoucherEntryDetails y
                         WHERE y.VoucherEntryCodeNo = v.VoucherEntryCodeNo
                           AND ((x.DebitAmount > 0 AND y.CreditAmount > 0) OR (x.CreditAmount > 0 AND y.DebitAmount > 0))) o
            WHERE x.AccCode LIKE N'102%'
        ) q
        ORDER BY CASE WHEN q.AccCode LIKE N'10200300001%' THEN 0 WHEN q.AccCode LIKE N'10200300004%' THEN 1 ELSE 2 END,
                 q.AccCode, q.VoucherDate, q.autoId;
END
GO

PRINT 'VoucherEntryForOperationalFundRequisitionApprovalF';
GO
/* Kept so older callers still work. All posting rules are in usp_OFR_ApproveAndPost. */
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE [dbo].[VoucherEntryForOperationalFundRequisitionApprovalF]
    @JobNo NVARCHAR(50),
    @LUser NVARCHAR(50) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @OFRNo NVARCHAR(50) = (SELECT OFRNo FROM dbo.CF_OperationalFundRequisitionEntry WHERE JobNo = @JobNo);
    EXEC dbo.usp_OFR_ApproveAndPost @Screen = N'APPROVAL', @OFRNo = @OFRNo, @UserName = @LUser, @Silent = 1;
END
GO

PRINT 'VoucherEntryforAdjustApprovalF';
GO
/* Kept so older callers still work. All posting rules are in usp_OFR_ApproveAndPost. */
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE [dbo].[VoucherEntryforAdjustApprovalF]
    @JobNo NVARCHAR(50),
    @LUser NVARCHAR(50) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @OFRNo NVARCHAR(50) = (SELECT OFRNo FROM dbo.CF_OperationalFundRequisitionEntry WHERE JobNo = @JobNo);
    EXEC dbo.usp_OFR_ApproveAndPost @Screen = N'ADJUST', @OFRNo = @OFRNo, @UserName = @LUser, @Silent = 1;
END
GO

PRINT 'usp_JobBill_SaveAndPost';
GO
/* =====================================================================================
   usp_JobBill_SaveAndPost   (Bill Entry)
   One procedure for preview, save and delete, with the sales journal voucher and narration.
     @Action = 'PREVIEW'  returns the journal, saves nothing
               'SAVE'     saves the bill and posts the voucher together; either both or nothing
               'DELETE'   deletes the bills in @BillNosJson with their sales vouchers
   Journal
     Dr  Trade Receivable - customer    bill amount less special discount
     Dr  Special Discount               special discount, when there is one
     Cr  C&F revenue of shipment mode   bill amount
   Messages for the user are raised as error 50010.
   Safe to run multiple times.
   ===================================================================================== */
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE [dbo].[usp_JobBill_SaveAndPost]
    @Action      NVARCHAR(10),
    @BillJson    NVARCHAR(MAX) = NULL,
    @BillNosJson NVARCHAR(MAX) = NULL,      -- ["bill","bill"]
    @UserName    NVARCHAR(50)  = NULL,
    @EmployeeID  NVARCHAR(50)  = NULL,
    @CompanyCode NVARCHAR(50)  = NULL,
    @LIP         NVARCHAR(50)  = NULL,
    @LMAC        NVARCHAR(50)  = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @Err NVARCHAR(500), @Now DATETIME = GETDATE(), @Lock INT, @Res NVARCHAR(255), @Money NVARCHAR(40);
    SET @UserName    = ISNULL(NULLIF(@UserName, N''), N'System');
    SET @EmployeeID  = ISNULL(NULLIF(@EmployeeID, N''), @UserName);
    SET @CompanyCode = ISNULL(NULLIF(@CompanyCode, N''), N'001');
    SET @LIP = ISNULL(@LIP, N''); SET @LMAC = ISNULL(@LMAC, N'');

    /* ================================= DELETE ================================= */
    IF @Action = N'DELETE'
    BEGIN
        DECLARE @Del TABLE (BillNo NVARCHAR(50) PRIMARY KEY, VCode NVARCHAR(50), VNo NVARCHAR(50), VStatus NVARCHAR(20));
        BEGIN TRY
            BEGIN TRANSACTION;

            INSERT INTO @Del (BillNo, VCode, VNo, VStatus)
            SELECT b.BillNo, v.VoucherEntryCodeNo, v.VoucherNo, v.Status
            FROM (SELECT DISTINCT i.BillNo FROM dbo.CF_BillEntry i WITH (UPDLOCK, HOLDLOCK) WHERE i.BillNo IN (SELECT [value] FROM OPENJSON(@BillNosJson))) b
            OUTER APPLY dbo.fn_Acc_SourceVoucher(N'BILL', b.BillNo) v;

            IF NOT EXISTS (SELECT 1 FROM @Del) SET @Err = N'Select at least one bill to delete.';
            IF @Err IS NULL
                SELECT TOP (1) @Err = N'Bill ' + d.BillNo + N' cannot be deleted. Payment ' + p.PaymentReceiveID + N' is received against it. Delete or change that payment first.'
                FROM @Del d INNER JOIN dbo.PaymentReceiveDetails p ON p.InvoiceNo = d.BillNo AND p.Amount <> 0;
            IF @Err IS NULL
                SELECT TOP (1) @Err = N'Bill ' + BillNo + N' cannot be deleted. Voucher ' + VNo + N' is already approved in accounts.' FROM @Del WHERE VStatus = N'Approved';
            IF @Err IS NULL
                SELECT TOP (1) @Err = N'Bill ' + d.BillNo + N' cannot be deleted. It has a bill adjustment.'
                FROM @Del d WHERE EXISTS (SELECT 1 FROM dbo.CF_BillAdjustmentEntry a WHERE a.BillNo = d.BillNo);
            IF @Err IS NOT NULL THROW 50010, @Err, 1;

            /* keep a copy in DeleteHistory, as before */
            DECLARE @H TABLE (Seq INT IDENTITY(1,1), TableName NVARCHAR(100), KeyNo NVARCHAR(50), Data NVARCHAR(MAX));
            INSERT INTO @H (TableName, KeyNo, Data)
            SELECT N'CF_BillEntry', d.BillNo, (SELECT * FROM dbo.CF_BillEntry b WHERE b.BillNo = d.BillNo FOR JSON PATH) FROM @Del d;
            INSERT INTO @H (TableName, KeyNo, Data)
            SELECT N'CF_BillEntryDetails', d.BillNo, (SELECT * FROM dbo.CF_BillEntryDetails b WHERE b.BillNo = d.BillNo FOR JSON PATH) FROM @Del d;
            INSERT INTO @H (TableName, KeyNo, Data)
            SELECT N'CF_BillEntryDetails_CHCHead', d.BillNo, (SELECT * FROM dbo.CF_BillEntryDetails_CHCHead b WHERE b.BillNo = d.BillNo FOR JSON PATH) FROM @Del d;
            INSERT INTO @H (TableName, KeyNo, Data)
            SELECT N'Acc_VoucherEntry', d.VNo, (SELECT * FROM dbo.Acc_VoucherEntry b WHERE b.VoucherEntryCodeNo = d.VCode FOR JSON PATH) FROM @Del d WHERE d.VCode IS NOT NULL;
            INSERT INTO @H (TableName, KeyNo, Data)
            SELECT N'Acc_VoucherEntryDetails', d.VNo, (SELECT * FROM dbo.Acc_VoucherEntryDetails b WHERE b.VoucherEntryCodeNo = d.VCode FOR JSON PATH) FROM @Del d WHERE d.VCode IS NOT NULL;

            DECLARE @Dhid NUMERIC(18,0) = (SELECT ISNULL(MAX(DHID), 0) FROM dbo.DeleteHistory);
            INSERT INTO dbo.DeleteHistory (DHID, TableName, LUser, LDate, LIP, LMAC, CompanyCode, UserInfoEmployeeID, Field1, Field2)
            SELECT @Dhid + Seq, TableName, @UserName, @Now, @LIP, @LMAC, @CompanyCode, @EmployeeID, KeyNo, Data FROM @H WHERE Data IS NOT NULL;

            DELETE FROM dbo.Acc_VoucherInvoicePaymentReceived WHERE VoucherNo IN (SELECT VNo FROM @Del);
            DELETE FROM dbo.Acc_VoucherEntryDetails WHERE VoucherEntryCodeNo IN (SELECT VCode FROM @Del);
            DELETE FROM dbo.Acc_VoucherEntry WHERE VoucherEntryCodeNo IN (SELECT VCode FROM @Del);
            DELETE FROM dbo.CF_BillEntryDetails WHERE BillNo IN (SELECT BillNo FROM @Del);
            DELETE FROM dbo.CF_BillEntryDetails_CHCHead WHERE BillNo IN (SELECT BillNo FROM @Del);
            DELETE FROM dbo.CF_BillEntry WHERE BillNo IN (SELECT BillNo FROM @Del);

            COMMIT TRANSACTION;
        END TRY
        BEGIN CATCH
            IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
            THROW;
        END CATCH
        SELECT CAST(1 AS BIT) AS Success, CONVERT(NVARCHAR(10), COUNT(*)) + CASE WHEN COUNT(*) = 1 THEN N' bill' ELSE N' bills' END + N' deleted with the sales voucher.' AS Message FROM @Del;
        RETURN;
    END

    /* ============================= PREVIEW and SAVE ============================= */
    DECLARE @BillNo NVARCHAR(50), @BillDate DATE, @JobNo NVARCHAR(50), @CustomerID NVARCHAR(50), @ModeID NVARCHAR(50), @Destination NVARCHAR(MAX), @Remarks NVARCHAR(MAX),
            @AgComm DECIMAL(18,2), @OnInv DECIMAL(18,2), @Amount DECIMAL(18,2), @Discount DECIMAL(18,2), @LCValue DECIMAL(18,2), @LCCur NVARCHAR(50),
            @InvValue DECIMAL(18,2), @InvCur NVARCHAR(50), @AssRate DECIMAL(18,2), @AssValue DECIMAL(18,2);

    SELECT @BillNo = NULLIF(LTRIM(RTRIM(j.billNo)), N''), @BillDate = j.billDate, @JobNo = LTRIM(RTRIM(j.jobNo)), @CustomerID = NULLIF(LTRIM(RTRIM(j.customerId)), N''),
           @ModeID = NULLIF(LTRIM(RTRIM(j.shipmentModeId)), N''), @Destination = j.destinationId, @Remarks = j.remarks, @AgComm = j.agComm, @OnInv = j.onInvVal,
           @Amount = j.amount, @Discount = ISNULL(j.specialDiscount, 0), @LCValue = j.lcValue, @LCCur = NULLIF(j.lcValCurrencyId, N''),
           @InvValue = j.invoiceValue, @InvCur = NULLIF(j.invValCurrencyId, N''), @AssRate = j.assessableRate, @AssValue = j.assessableValue
    FROM OPENJSON(@BillJson) WITH (
        billNo NVARCHAR(50) '$.billNo', billDate DATE '$.billDate', jobNo NVARCHAR(50) '$.jobNo', customerId NVARCHAR(50) '$.customerId', shipmentModeId NVARCHAR(50) '$.shipmentModeId', destinationId NVARCHAR(200) '$.destinationId', remarks NVARCHAR(2000) '$.remarks',
        agComm DECIMAL(18,2) '$.agComm', onInvVal DECIMAL(18,2) '$.onInvVal', amount DECIMAL(18,2) '$.amount', specialDiscount DECIMAL(18,2) '$.specialDiscount', lcValue DECIMAL(18,2) '$.lcValue', lcValCurrencyId NVARCHAR(50) '$.lcValCurrencyId',
        invoiceValue DECIMAL(18,2) '$.invoiceValue', invValCurrencyId NVARCHAR(50) '$.invValCurrencyId', assessableRate DECIMAL(18,2) '$.assessableRate', assessableValue DECIMAL(18,2) '$.assessableValue') j;

    DECLARE @Chc TABLE (RowNo INT IDENTITY(1,1), CHCID NVARCHAR(50), BillHead NVARCHAR(500), Descr NVARCHAR(500), Amount DECIMAL(18,2), IsRec NVARCHAR(50));
    INSERT INTO @Chc (CHCID, BillHead, Descr, Amount, IsRec)
    SELECT ISNULL(chcid, N''), billHead, description, ISNULL(billAmount, 0), CASE WHEN isReceiptable LIKE N'Y%' THEN N'Y' WHEN isReceiptable LIKE N'N%' THEN N'N' ELSE N'' END
    FROM OPENJSON(@BillJson, '$.chcItems') WITH (chcid NVARCHAR(50) '$.chcid', billHead NVARCHAR(500) '$.billHead', description NVARCHAR(500) '$.description', billAmount DECIMAL(18,2) '$.billAmount', isReceiptable NVARCHAR(50) '$.isReceiptable');

    DECLARE @Exp TABLE (RowNo INT IDENTITY(1,1), HeadID NVARCHAR(50), BillHead NVARCHAR(500), Confirm DECIMAL(18,2), Amount DECIMAL(18,2));
    INSERT INTO @Exp (HeadID, BillHead, Confirm, Amount)
    SELECT ISNULL(expenseHeadId, N''), billHead, confirmAmt, ISNULL(billAmt, 0)
    FROM OPENJSON(@BillJson, '$.expenseItems') WITH (expenseHeadId NVARCHAR(50) '$.expenseHeadId', billHead NVARCHAR(500) '$.billHead', confirmAmt DECIMAL(18,2) '$.confirmAmt', billAmt DECIMAL(18,2) '$.billAmt');

    /* one save at a time per job, locked before anything is read */
    IF @Action = N'SAVE'
    BEGIN
        SET @Res = N'BILL_POST_' + ISNULL(@JobNo, N'');
        BEGIN TRANSACTION;
        EXEC @Lock = sp_getapplock @Resource = @Res, @LockMode = 'Exclusive', @LockOwner = 'Transaction', @LockTimeout = 15000;
        IF @Lock < 0 BEGIN ROLLBACK TRANSACTION; THROW 50010, N'Another user is saving this bill. Try again.', 1; END
    END

    DECLARE @DocTC NUMERIC(18,0), @DocCustomer NVARCHAR(50), @DocMode NVARCHAR(50), @BillTC NUMERIC(18,0), @OtherBill NVARCHAR(50), @BranchCode NVARCHAR(50),
            @CustomerName NVARCHAR(300), @ModeName NVARCHAR(100), @RevCode NVARCHAR(50), @CustCode NVARCHAR(50), @CustAcc NVARCHAR(400), @RevAcc NVARCHAR(400), @DiscCode NVARCHAR(50), @DiscAcc NVARCHAR(400),
            @VCode NVARCHAR(50), @VNo NVARCHAR(50), @VStatus NVARCHAR(20), @VDate DATE, @OldNarration NVARCHAR(MAX), @Received DECIMAL(18,2) = 0, @LineTotal DECIMAL(18,2), @Net DECIMAL(18,2),
            @Narration NVARCHAR(MAX) = N'', @Info NVARCHAR(200) = N'', @SameJournal BIT = 0;

    SELECT TOP (1) @DocTC = TC, @DocCustomer = CustomerID, @DocMode = ExpenseTypeID, @BranchCode = NULLIF(BranchCode, N'') FROM dbo.Sep_Documentation WHERE JobNo = @JobNo ORDER BY TC;
    SET @BillNo = ISNULL(@BillNo, @JobNo);
    SELECT TOP (1) @BillTC = TC, @OtherBill = JobNo FROM dbo.CF_BillEntry WHERE BillNo = @BillNo ORDER BY TC DESC;
    IF NULLIF(@JobNo, N'') IS NULL SET @Err = N'Select a job first.';
    ELSE IF @DocTC IS NULL SET @Err = N'Job ' + @JobNo + N' is not found.';
    ELSE IF @BillTC IS NOT NULL AND ISNULL(@OtherBill, @JobNo) <> @JobNo SET @Err = N'Bill No. ' + @BillNo + N' already belongs to job ' + @OtherBill + N'.';
    IF @Err IS NULL AND @BillTC IS NULL
    BEGIN
        SET @OtherBill = NULL;
        SELECT TOP (1) @OtherBill = BillNo FROM dbo.CF_BillEntry WHERE JobNo = @JobNo;
        IF @OtherBill IS NOT NULL SET @Err = N'This job is already billed. Bill No. ' + @OtherBill + N'.';
    END

    SET @CustomerID = ISNULL(@CustomerID, @DocCustomer);
    SET @ModeID     = ISNULL(@ModeID, @DocMode);
    SET @BillDate   = ISNULL(@BillDate, CAST(@Now AS DATE));
    SET @LineTotal  = ISNULL((SELECT SUM(Amount) FROM @Chc), 0) + ISNULL((SELECT SUM(Amount) FROM @Exp), 0);
    IF ISNULL(@Amount, 0) <= 0 SET @Amount = @LineTotal;
    SET @Net = @Amount - @Discount;

    IF @Err IS NULL AND (EXISTS (SELECT 1 FROM @Chc WHERE Amount < 0) OR EXISTS (SELECT 1 FROM @Exp WHERE Amount < 0)) SET @Err = N'A bill line cannot be negative.';
    IF @Err IS NULL AND @Amount <= 0 SET @Err = N'Enter the bill amount, or include at least one charge.';
    IF @Err IS NULL AND @Discount < 0 SET @Err = N'Special discount cannot be negative.';
    IF @Err IS NULL AND @Net <= 0 SET @Err = N'Special discount must be less than the bill amount.';
    IF @Err IS NULL AND @BillDate > CAST(@Now AS DATE) SET @Err = N'Bill date cannot be in the future.';

    /* accounts: exact match only. A wrong customer is never used as a fallback. */
    IF @Err IS NULL
    BEGIN
        SELECT @CustomerName = LTRIM(RTRIM(CustomerName)) FROM dbo.Sales_Customer WHERE CustomerID = @CustomerID;
        SELECT TOP (1) @CustCode = AccCode, @CustAcc = AccName FROM dbo.vw_Acc_Account
        WHERE SubSubCode = N'10200100001' AND (KeyId = @CustomerID OR AccName = @CustomerName) ORDER BY CASE WHEN KeyId = @CustomerID THEN 0 ELSE 1 END, AccCode;

        SELECT @ModeName = LTRIM(RTRIM(ExpenseType)), @RevCode = NULLIF(LTRIM(RTRIM(RevenueLedgerCodeNo)), N'') FROM dbo.CF_Def_ExpenseType WHERE ExpenseTypeID = @ModeID;
        SELECT TOP (1) @RevCode = AccCode, @RevAcc = AccName FROM dbo.vw_Acc_Account
        WHERE GroupCode LIKE N'4%' AND (AccCode = @RevCode OR SubSubCode = @RevCode) ORDER BY AccCode;

        IF @CustomerName IS NULL SET @Err = N'The customer of this job is not found.';
        ELSE IF @CustCode IS NULL SET @Err = N'Customer ' + @CustomerName + N' (' + @CustomerID + N') has no Trade Receivable account in the Chart of Accounts. Create it first.';
        ELSE IF @RevAcc IS NULL SET @Err = N'Shipment mode ' + ISNULL(@ModeName, N'') + N' has no revenue account. Set Revenue Ledger in Shipment Mode setup.';
    END
    IF @Err IS NULL AND @Discount > 0
    BEGIN
        SELECT TOP (1) @DiscCode = AccCode, @DiscAcc = AccName FROM dbo.vw_Acc_Account WHERE SubSubCode = N'30201400001' ORDER BY AccCode;
        IF @DiscCode IS NULL SET @Err = N'Special Discount account (30201400001) is not in the Chart of Accounts.';
    END

    /* payments and voucher of an existing bill */
    IF @Err IS NULL AND @BillTC IS NOT NULL
    BEGIN
        SELECT @Received = ISNULL(SUM(Amount), 0) FROM dbo.PaymentReceiveDetails WHERE InvoiceNo = @BillNo;
        SELECT @VCode = VoucherEntryCodeNo, @VNo = VoucherNo, @VStatus = Status, @VDate = VoucherDate, @OldNarration = Narration FROM dbo.fn_Acc_SourceVoucher(N'BILL', @BillNo);
        SET @Money = CONVERT(NVARCHAR(30), CAST(@Received AS MONEY), 1);
        IF @Received > @Net SET @Err = N'Tk. ' + @Money + N' is already received against this bill. The net amount cannot be less than that.';
    END

    /* journal */
    DECLARE @J TABLE (RowNo INT IDENTITY(1,1) PRIMARY KEY, AccCode NVARCHAR(50), AccName NVARCHAR(400), Debit DECIMAL(18,2), Credit DECIMAL(18,2));
    IF @Err IS NULL
    BEGIN
        INSERT INTO @J VALUES (@CustCode, @CustAcc, @Net, 0);
        IF @Discount > 0 INSERT INTO @J VALUES (@DiscCode, @DiscAcc, @Discount, 0);
        INSERT INTO @J VALUES (@RevCode, @RevAcc, 0, @Amount);
        SET @Narration = N'Being revenue recognized for ' + @ModeName + N' services rendered to ' + @CustomerName + N' against Job No. ' + @JobNo
                       + CASE WHEN @BillNo <> @JobNo THEN N', Bill No. ' + @BillNo ELSE N'' END
                       + CASE WHEN @Discount > 0 THEN N', after special discount of Tk. ' + CONVERT(NVARCHAR(30), CAST(@Discount AS MONEY), 1) ELSE N'' END + N'.';

        /* an approved voucher is not touched; the bill can still be saved when the accounts do not change */
        IF @VCode IS NOT NULL AND @VDate = @BillDate
           AND NOT EXISTS (SELECT AccCode, Debit, Credit FROM @J EXCEPT SELECT AccCode, DebitAmount, CreditAmount FROM dbo.Acc_VoucherEntryDetails WHERE VoucherEntryCodeNo = @VCode)
           AND (SELECT COUNT(*) FROM @J) = (SELECT COUNT(*) FROM dbo.Acc_VoucherEntryDetails WHERE VoucherEntryCodeNo = @VCode)
            SET @SameJournal = 1;
        IF @VStatus = N'Approved' AND @SameJournal = 0
            SET @Err = N'Voucher ' + @VNo + N' of this bill is approved in accounts. Amount, date, customer and shipment mode cannot be changed.';
    END

    IF @Amount <> @LineTotal AND @LineTotal > 0
        SET @Info = N'Included charges total Tk. ' + CONVERT(NVARCHAR(30), CAST(@LineTotal AS MONEY), 1) + N', bill amount is Tk. ' + CONVERT(NVARCHAR(30), CAST(@Amount AS MONEY), 1) + N'.';

    IF @Action = N'PREVIEW'
    BEGIN
        SELECT CAST(CASE WHEN @Err IS NULL THEN 1 ELSE 0 END AS BIT) AS Success, ISNULL(@Err, N'') AS Message, @VCode AS VoucherEntryCodeNo, @VNo AS VoucherNo,
               @BillDate AS VoucherDate, CASE WHEN @Err IS NULL THEN @Narration ELSE N'' END AS Narration, @Info AS CaseText, @BillNo AS ReferenceNo,
               N'Journal Voucher' AS VoucherTypeName, @Amount AS TotalDebit, @Amount AS TotalCredit;
        SELECT RowNo AS SN, AccCode, AccName, Debit, Credit FROM @J WHERE @Err IS NULL ORDER BY RowNo;
        RETURN;
    END

    IF @Err IS NOT NULL
    BEGIN
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW 50010, @Err, 1;
    END

    BEGIN TRY
        IF @BillTC IS NULL
        BEGIN
            INSERT INTO dbo.CF_BillEntry
                (BillNo, BillDate, JobNo, ExpenseTypeID, CustomerID, Address, MaterialDescription, BLNo, BLDate, BENo, BEDate, INVNo, INVDate, IPNo, IPDate, DocRecvDate,
                 CompanyCode, EmployeeID, MinimumAgencyCommission, OnInvoiceValue, Remarks, ContainerNo, Quantity, QUnitTypeID, DocWeight, WUnitTypeID,
                 LCValue, LCurrencyID, Destination, BillAmount, SpecialDiscount, InvoiceCurrencyID, InvoiceValue, AssessableRate, AssessableValue, ROTNo, LUser, LDate, LIP, LMAC)
            SELECT @BillNo, @BillDate, d.JobNo, @ModeID, @CustomerID, LEFT(d.CustomerAddress, 500), LEFT(d.MaterialDescription, 500), ISNULL(d.BillNo, N''), d.BLDate, d.BENo, d.BEDate, d.InvoiceNo, d.InvoiceDate, d.IPNo, d.IPDate, d.DocReceivedDate,
                   @CompanyCode, @EmployeeID, @AgComm, @OnInv, @Remarks, d.ContainerNo, d.Quntity1, d.Unit1, d.Quntity2, d.Unit2,
                   ISNULL(@LCValue, d.LCValue), ISNULL(@LCCur, d.CurrencyId), @Destination, @Amount, NULLIF(@Discount, 0), ISNULL(@InvCur, d.InvoiceCurrencyID), ISNULL(@InvValue, d.InvoiceValue),
                   ISNULL(@AssRate, d.AssessableRate), ISNULL(@AssValue, d.AssessableValue), d.Vessel_RottNo, @UserName, @Now, @LIP, @LMAC
            FROM dbo.Sep_Documentation d WHERE d.TC = @DocTC;
        END
        ELSE
        BEGIN
            UPDATE dbo.CF_BillEntry
            SET BillDate = @BillDate, ExpenseTypeID = @ModeID, CustomerID = @CustomerID, Remarks = @Remarks, Destination = @Destination, MinimumAgencyCommission = @AgComm,
                OnInvoiceValue = @OnInv, BillAmount = @Amount, SpecialDiscount = NULLIF(@Discount, 0), LCValue = ISNULL(@LCValue, LCValue), LCurrencyID = ISNULL(@LCCur, LCurrencyID),
                InvoiceValue = ISNULL(@InvValue, InvoiceValue), InvoiceCurrencyID = ISNULL(@InvCur, InvoiceCurrencyID), AssessableRate = ISNULL(@AssRate, AssessableRate),
                AssessableValue = ISNULL(@AssValue, AssessableValue), ModifyDate = @Now, LUser = @UserName, LIP = @LIP, LMAC = @LMAC
            WHERE TC = @BillTC;
            DELETE FROM dbo.CF_BillEntryDetails WHERE BillNo = @BillNo;
            DELETE FROM dbo.CF_BillEntryDetails_CHCHead WHERE BillNo = @BillNo;
        END

        INSERT INTO dbo.CF_BillEntryDetails_CHCHead (BillNo, JobNo, CHCID, BillAmount, LUser, LDate, LIP, LMAC, CompanyCode, EmployeeID, BillHead, CHCHeadDescription, IsReceiptable)
        SELECT @BillNo, @JobNo, CHCID, Amount, @UserName, @Now, @LIP, @LMAC, @CompanyCode, @EmployeeID, BillHead, Descr, IsRec FROM @Chc ORDER BY RowNo;

        INSERT INTO dbo.CF_BillEntryDetails (BillDetailsID, BillNo, ExpenseHeadID, ActualAmount, ExpenseBillAmount, BillHead, LUser, LDate, LIP, LMAC, CompanyCode, EmployeeID)
        SELECT RIGHT(N'0000' + CONVERT(NVARCHAR(5), RowNo), 4), @BillNo, HeadID, Confirm, Amount, BillHead, @UserName, @Now, @LIP, @LMAC, @CompanyCode, @EmployeeID FROM @Exp ORDER BY RowNo;

        IF @VStatus = N'Approved'
            SET @Info = N'Bill updated. Approved voucher ' + @VNo + N' is unchanged.';
        ELSE
        BEGIN
            DECLARE @LinesJson NVARCHAR(MAX) = (SELECT AccCode AS code, AccName AS name, Debit AS dr, Credit AS cr FROM @J ORDER BY RowNo FOR JSON PATH);
            SET @BranchCode = ISNULL(@BranchCode, N'02');
            SET @Info = CASE WHEN @BillTC IS NULL THEN N'Bill saved.' ELSE N'Bill updated.' END;
            EXEC dbo.usp_Acc_SaveVoucher @VoucherCode = @VCode OUTPUT, @VoucherNo = @VNo OUTPUT, @TypeCode = N'5', @Period = N'From Bill Entry', @VoucherDate = @BillDate, @Narration = @Narration,
                 @InvoiceNo = @BillNo, @Reference = @BillNo, @BranchCode = @BranchCode, @CompanyCode = @CompanyCode, @EmployeeID = @EmployeeID, @User = @UserName, @LIP = @LIP, @LMAC = @LMAC, @LinesJson = @LinesJson;
            SET @Info = @Info + N' Journal voucher ' + @VNo + N' posted.';
        END
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH

    SELECT CAST(1 AS BIT) AS Success, @Info AS Message, @VCode AS VoucherEntryCodeNo, @VNo AS VoucherNo, @BillDate AS VoucherDate, @Narration AS Narration, N'' AS CaseText,
           @BillNo AS ReferenceNo, N'Journal Voucher' AS VoucherTypeName, @Amount AS TotalDebit, @Amount AS TotalCredit;
    SELECT RowNo AS SN, AccCode, AccName, Debit, Credit FROM @J ORDER BY RowNo;
END
GO

PRINT 'usp_JobBill_GetGrid';
GO
/* =====================================================================================
   usp_JobBill_GetGrid
   One procedure for both grids of Bill Entry, with paging, search, filter and sorting in SQL.
     @Grid = 'JOBS'   jobs without a bill (top grid)
             'BILLS'  bills with amount, due, JV number and voucher status (bottom grid)
   Result set 1: TotalCount, FilteredCount   2: rows of the requested page
   Safe to run multiple times.
   ===================================================================================== */
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE [dbo].[usp_JobBill_GetGrid]
    @Grid       NVARCHAR(10),
    @PageNumber INT           = 1,
    @PageSize   INT           = 10,
    @SearchTerm NVARCHAR(200) = NULL,
    @SortColumn NVARCHAR(50)  = NULL,
    @SortOrder  NVARCHAR(4)   = N'desc',
    @CustomerId NVARCHAR(50)  = NULL,
    @ModeId     NVARCHAR(50)  = NULL,
    @DateFrom   DATE          = NULL,
    @DateTo     DATE          = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET @SearchTerm = NULLIF(LTRIM(RTRIM(@SearchTerm)), N'');
    SET @CustomerId = NULLIF(LTRIM(RTRIM(@CustomerId)), N'');
    IF ISNULL(@PageNumber, 0) < 1 SET @PageNumber = 1;
    IF @PageSize IS NULL OR @PageSize = 0 SET @PageSize = 10;

    DECLARE @From NVARCHAR(200), @Where NVARCHAR(MAX) = N' 1 = 1', @Search NVARCHAR(MAX) = N'', @Order NVARCHAR(400), @Sort NVARCHAR(50) = LOWER(ISNULL(@SortColumn, N'')),
            @Dir NVARCHAR(5) = CASE WHEN LOWER(@SortOrder) = N'asc' THEN N' ASC' ELSE N' DESC' END,
            @Sql NVARCHAR(MAX), @Total INT = 0, @Filtered INT = 0, @Like NVARCHAR(420), @SearchDate DATE, @Offset INT = 0, @Dummy INT;

    CREATE TABLE #Keys (Seq INT IDENTITY(1,1) PRIMARY KEY, Id NUMERIC(18,0) NOT NULL);
    CREATE TABLE #Cust (CustomerID NVARCHAR(50) COLLATE DATABASE_DEFAULT PRIMARY KEY);
    CREATE TABLE #VBill (BillNo NVARCHAR(50) COLLATE DATABASE_DEFAULT PRIMARY KEY);
    SET @ModeId = NULLIF(LTRIM(RTRIM(@ModeId)), N'');

    IF @Grid = N'BILLS' SET @From = N' FROM dbo.CF_BillEntry x';
    ELSE
    BEGIN
        SET @From = N' FROM dbo.Sep_Documentation x';
        SET @Where = N' NOT EXISTS (SELECT 1 FROM dbo.CF_BillEntry b WHERE b.JobNo = x.JobNo)';
    END

    /* ---------- filters ---------- */
    IF @CustomerId IS NOT NULL SET @Where += N' AND x.CustomerID = @CustomerId';
    IF @ModeId     IS NOT NULL SET @Where += N' AND x.ExpenseTypeID = @ModeId';
    IF @DateFrom   IS NOT NULL SET @Where += CASE WHEN @Grid = N'BILLS' THEN N' AND x.BillDate >= @DateFrom' ELSE N' AND x.[Date] >= @DateFrom' END;
    IF @DateTo     IS NOT NULL SET @Where += CASE WHEN @Grid = N'BILLS' THEN N' AND x.BillDate < DATEADD(DAY, 1, @DateTo)' ELSE N' AND x.[Date] < DATEADD(DAY, 1, @DateTo)' END;

    /* ---------- search ---------- */
    IF @SearchTerm IS NOT NULL
    BEGIN
        SET @Like = N'%' + REPLACE(REPLACE(REPLACE(@SearchTerm, N'[', N'[[]'), N'%', N'[%]'), N'_', N'[_]') + N'%';
        SET @SearchDate = COALESCE(TRY_CONVERT(DATE, @SearchTerm, 103), TRY_CONVERT(DATE, @SearchTerm, 23));
        INSERT INTO #Cust SELECT CustomerID FROM dbo.Sales_Customer WHERE CustomerName LIKE @Like;
        IF @Grid = N'BILLS' AND @SearchTerm LIKE N'JV%'
            INSERT INTO #VBill SELECT DISTINCT TOP (5000) v.InvoiceNo FROM dbo.Acc_VoucherEntry v WHERE v.VoucherNo LIKE SUBSTRING(@Like, 2, 420) AND v.InvoiceNo > N'';

        SET @Search = N' AND (x.JobNo LIKE @Like OR x.BENo LIKE @Like OR x.CustomerID IN (SELECT CustomerID FROM #Cust)'
            + N' OR x.ExpenseTypeID IN (SELECT t.ExpenseTypeID FROM dbo.CF_Def_ExpenseType t WHERE t.ExpenseType LIKE @Like)'
            + CASE WHEN @Grid = N'BILLS'
                   THEN N' OR x.BillNo LIKE @Like OR x.BillNo IN (SELECT BillNo FROM #VBill) OR EXISTS (SELECT 1 FROM dbo.Sep_Documentation d WHERE d.JobNo = x.JobNo AND d.HAWB LIKE @Like)'
                      + CASE WHEN @SearchDate IS NULL THEN N'' ELSE N' OR CAST(x.BillDate AS DATE) = @SearchDate' END
                   ELSE N' OR x.InvoiceNo LIKE @Like' + CASE WHEN @SearchDate IS NULL THEN N'' ELSE N' OR CAST(x.[Date] AS DATE) = @SearchDate OR CAST(x.DocReceivedDate AS DATE) = @SearchDate' END
              END + N')';
    END

    /* ---------- sort: white list only ---------- */
    SET @Order = CASE
        WHEN @Sort = N'jobno' THEN N'x.JobNo'
        WHEN @Sort = N'beno'  THEN N'x.BENo'
        WHEN @Sort IN (N'customername', N'customer') THEN N'(SELECT TOP (1) LEFT(c.CustomerName, 200) FROM dbo.Sales_Customer c WHERE c.CustomerID = x.CustomerID)'
        WHEN @Sort = N'shipmentmode' THEN N'(SELECT TOP (1) t.ExpenseType FROM dbo.CF_Def_ExpenseType t WHERE t.ExpenseTypeID = x.ExpenseTypeID)'
        WHEN @Grid = N'JOBS'  AND @Sort = N'jobdate'         THEN N'x.[Date]'
        WHEN @Grid = N'JOBS'  AND @Sort = N'docreceiveddate' THEN N'x.DocReceivedDate'
        WHEN @Grid = N'JOBS'  AND @Sort = N'invoice'         THEN N'x.InvoiceNo'
        WHEN @Grid = N'BILLS' AND @Sort = N'billdate'        THEN N'x.BillDate'
        WHEN @Grid = N'BILLS' AND @Sort = N'netamount'       THEN N'ISNULL(x.BillAmount, 0) - ISNULL(x.SpecialDiscount, 0)'
        ELSE N'' END;
    SET @Order = CASE WHEN @Order = N'' THEN N'x.TC' + @Dir ELSE @Order + @Dir + N', x.TC DESC' END;

    DECLARE @Params NVARCHAR(500) = N'@CustomerId NVARCHAR(50), @ModeId NVARCHAR(50), @DateFrom DATE, @DateTo DATE, @Like NVARCHAR(420), @SearchDate DATE, @Offset INT, @Fetch INT, @Cnt INT OUTPUT';

    /* ---------- counts ---------- */
    SET @Sql = N'SELECT @Cnt = COUNT(*)' + @From + N' WHERE' + @Where + N' OPTION (RECOMPILE);';
    EXEC sp_executesql @Sql, @Params, @CustomerId, @ModeId, @DateFrom, @DateTo, @Like, @SearchDate, 0, 0, @Total OUTPUT;
    SET @Filtered = @Total;
    IF @Search <> N'' AND @Total > 0
    BEGIN
        SET @Sql = N'SELECT @Cnt = COUNT(*)' + @From + N' WHERE' + @Where + @Search + N' OPTION (RECOMPILE);';
        EXEC sp_executesql @Sql, @Params, @CustomerId, @ModeId, @DateFrom, @DateTo, @Like, @SearchDate, 0, 0, @Filtered OUTPUT;
    END

    /* ---------- keys of the page only ---------- */
    IF @Filtered > 0
    BEGIN
        IF @PageSize < 0 BEGIN SET @PageNumber = 1; SET @PageSize = @Filtered; END
        ELSE IF CAST(@PageNumber - 1 AS BIGINT) * @PageSize >= @Filtered SET @PageNumber = (@Filtered - 1) / @PageSize + 1;
        SET @Offset = (@PageNumber - 1) * @PageSize;
        SET @Sql = N'INSERT INTO #Keys (Id) SELECT x.TC' + @From + N' WHERE' + @Where + @Search
                 + N' ORDER BY ' + @Order + N' OFFSET @Offset ROWS FETCH NEXT @Fetch ROWS ONLY OPTION (RECOMPILE);';
        EXEC sp_executesql @Sql, @Params, @CustomerId, @ModeId, @DateFrom, @DateTo, @Like, @SearchDate, @Offset, @PageSize, @Dummy OUTPUT;
    END

    SELECT @Total AS TotalCount, @Filtered AS FilteredCount;

    IF @Grid = N'BILLS'
        SELECT b.TC, b.BillNo, b.BillDate, b.JobNo, t.ExpenseType AS ShipmentMode, COALESCE(c.CustomerName, b.CustomerID) AS Customer,
               COALESCE(b.DeliveryDate, d.DateofClearence) AS DeliveryDate, d.HAWB, COALESCE(NULLIF(b.BENo, N''), d.BENo) AS BENo, COALESCE(b.InvoiceValue, d.InvoiceValue) AS InvoiceValue,
               a.Net AS NetAmount, r.Received, a.Net - r.Received AS Due,
               v.VoucherNo, ISNULL(v.Status, N'') AS VoucherStatus
        FROM #Keys k
        INNER JOIN dbo.CF_BillEntry b ON b.TC = k.Id
        CROSS APPLY (SELECT ISNULL(b.BillAmount, 0) - ISNULL(b.SpecialDiscount, 0) AS Net) a
        OUTER APPLY (SELECT TOP (1) i.CustomerName FROM dbo.Sales_Customer i WHERE i.CustomerID = b.CustomerID) c
        OUTER APPLY (SELECT TOP (1) i.ExpenseType FROM dbo.CF_Def_ExpenseType i WHERE i.ExpenseTypeID = b.ExpenseTypeID) t
        OUTER APPLY (SELECT TOP (1) i.HAWB, i.BENo, i.DateofClearence, i.InvoiceValue FROM dbo.Sep_Documentation i WHERE i.JobNo = b.JobNo) d
        OUTER APPLY (SELECT ISNULL(SUM(i.Amount), 0) AS Received FROM dbo.PaymentReceiveDetails i WHERE i.InvoiceNo = b.BillNo) r
        OUTER APPLY dbo.fn_Acc_SourceVoucher(N'BILL', b.BillNo) v
        ORDER BY k.Seq;
    ELSE
        SELECT CAST(d.TC AS INT) AS Id, d.JobNo, d.[Date] AS JobDate, t.ExpenseType AS ShipmentMode, c.CustomerName, COALESCE(c.CustomerAddress, d.CustomerAddress) AS CustomerAddress,
               d.DocReceivedDate, d.InvoiceNo AS Invoice, d.BENo AS Beno
        FROM #Keys k
        INNER JOIN dbo.Sep_Documentation d ON d.TC = k.Id
        OUTER APPLY (SELECT TOP (1) i.CustomerName, i.CustomerAddress FROM dbo.Sales_Customer i WHERE i.CustomerID = d.CustomerID) c
        OUTER APPLY (SELECT TOP (1) i.ExpenseType FROM dbo.CF_Def_ExpenseType i WHERE i.ExpenseTypeID = d.ExpenseTypeID) t
        ORDER BY k.Seq;
END
GO

PRINT 'usp_PaymentReceive_SaveAndPost';
GO
/* =====================================================================================
   usp_PaymentReceive_SaveAndPost   (Payment Receive Entry)
   One procedure for preview, save and delete, with the receipt voucher and narration.
     @Action = 'PREVIEW' | 'SAVE' | 'DELETE'
   Journal (lines with no amount are left out)
     Dr  Cash or Bank                   amount - AIT - bank fee
     Dr  Advance Income Tax Payment     AIT
     Dr  Bank Charges & Commission      bank fee
     Cr  Trade Receivable - customer    amount settled against bills
     Cr  Customer Advance - customer    amount received above the bills
   Bills: the ticked bills ("invoices"), or typed bill numbers ("againstBillList"), or with
   "autoAllocate": true the customer's unpaid bills, oldest first. With none of them it is an advance.
   Voucher type: cash = CRV, bank = BRV. Saved with the payment in one transaction.
   Messages for the user are raised as error 50010.
   Safe to run multiple times.
   ===================================================================================== */
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE [dbo].[usp_PaymentReceive_SaveAndPost]
    @Action         NVARCHAR(10),
    @PaymentJson    NVARCHAR(MAX) = NULL,
    @PaymentIdsJson NVARCHAR(MAX) = NULL,      -- ["PRN26000001"]
    @UserName       NVARCHAR(50)  = NULL,
    @EmployeeID     NVARCHAR(50)  = NULL,
    @CompanyCode    NVARCHAR(50)  = NULL,
    @LIP            NVARCHAR(50)  = NULL,
    @LMAC           NVARCHAR(50)  = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @Err NVARCHAR(500), @Now DATETIME = GETDATE(), @Lock INT, @Res NVARCHAR(255);
    SET @UserName    = ISNULL(NULLIF(@UserName, N''), N'System');
    SET @EmployeeID  = ISNULL(@EmployeeID, N'');
    SET @CompanyCode = ISNULL(NULLIF(@CompanyCode, N''), N'001');
    SET @LIP = ISNULL(@LIP, N''); SET @LMAC = ISNULL(@LMAC, N'');

    /* ================================= DELETE ================================= */
    IF @Action = N'DELETE'
    BEGIN
        DECLARE @Del TABLE (Id NVARCHAR(50) PRIMARY KEY, VCode NVARCHAR(50), VNo NVARCHAR(50), VStatus NVARCHAR(20));
        BEGIN TRY
            BEGIN TRANSACTION;
            INSERT INTO @Del (Id, VCode, VNo, VStatus)
            SELECT p.PaymentReceiveID, v.VoucherEntryCodeNo, v.VoucherNo, v.Status
            FROM (SELECT DISTINCT i.PaymentReceiveID FROM dbo.PaymentReceive i WITH (UPDLOCK, HOLDLOCK) WHERE i.PaymentReceiveID IN (SELECT [value] FROM OPENJSON(@PaymentIdsJson))) p
            OUTER APPLY dbo.fn_Acc_SourceVoucher(N'PAYMENT', p.PaymentReceiveID) v;

            IF NOT EXISTS (SELECT 1 FROM @Del) SET @Err = N'Select at least one payment to delete.';
            IF @Err IS NULL
                SELECT TOP (1) @Err = N'Payment ' + Id + N' cannot be deleted. Voucher ' + VNo + N' is already approved in accounts.' FROM @Del WHERE VStatus = N'Approved';
            IF @Err IS NOT NULL THROW 50010, @Err, 1;

            DECLARE @H TABLE (Seq INT IDENTITY(1,1), TableName NVARCHAR(100), KeyNo NVARCHAR(50), Data NVARCHAR(MAX));
            INSERT INTO @H (TableName, KeyNo, Data)
            SELECT N'PaymentReceive', d.Id, (SELECT * FROM dbo.PaymentReceive b WHERE b.PaymentReceiveID = d.Id FOR JSON PATH) FROM @Del d;
            INSERT INTO @H (TableName, KeyNo, Data)
            SELECT N'PaymentReceiveDetails', d.Id, (SELECT * FROM dbo.PaymentReceiveDetails b WHERE b.PaymentReceiveID = d.Id FOR JSON PATH) FROM @Del d;
            INSERT INTO @H (TableName, KeyNo, Data)
            SELECT N'Acc_VoucherEntry', d.VNo, (SELECT * FROM dbo.Acc_VoucherEntry b WHERE b.VoucherEntryCodeNo = d.VCode FOR JSON PATH) FROM @Del d WHERE d.VCode IS NOT NULL;
            INSERT INTO @H (TableName, KeyNo, Data)
            SELECT N'Acc_VoucherEntryDetails', d.VNo, (SELECT * FROM dbo.Acc_VoucherEntryDetails b WHERE b.VoucherEntryCodeNo = d.VCode FOR JSON PATH) FROM @Del d WHERE d.VCode IS NOT NULL;

            DECLARE @Dhid NUMERIC(18,0) = (SELECT ISNULL(MAX(DHID), 0) FROM dbo.DeleteHistory);
            INSERT INTO dbo.DeleteHistory (DHID, TableName, LUser, LDate, LIP, LMAC, CompanyCode, UserInfoEmployeeID, Field1, Field2)
            SELECT @Dhid + Seq, TableName, @UserName, @Now, @LIP, @LMAC, @CompanyCode, @EmployeeID, KeyNo, Data FROM @H WHERE Data IS NOT NULL;

            DELETE FROM dbo.Acc_VoucherInvoicePaymentReceived WHERE VoucherNo IN (SELECT VNo FROM @Del);
            DELETE FROM dbo.Acc_VoucherEntryDetails WHERE VoucherEntryCodeNo IN (SELECT VCode FROM @Del);
            DELETE FROM dbo.Acc_VoucherEntry WHERE VoucherEntryCodeNo IN (SELECT VCode FROM @Del);
            DELETE FROM dbo.PaymentReceiveDetails WHERE PaymentReceiveID IN (SELECT Id FROM @Del);
            DELETE FROM dbo.PaymentReceive WHERE PaymentReceiveID IN (SELECT Id FROM @Del);
            COMMIT TRANSACTION;
        END TRY
        BEGIN CATCH
            IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
            THROW;
        END CATCH
        SELECT CAST(1 AS BIT) AS Success, CONVERT(NVARCHAR(10), COUNT(*)) + CASE WHEN COUNT(*) = 1 THEN N' payment' ELSE N' payments' END + N' deleted with the receipt voucher.' AS Message FROM @Del;
        RETURN;
    END

    /* ============================= PREVIEW and SAVE ============================= */
    DECLARE @TC NUMERIC(18,0), @Id NVARCHAR(50), @Date DATE, @MRNo NVARCHAR(50), @MRDate DATE, @CustomerID NVARCHAR(50), @BillText NVARCHAR(MAX), @PayType NVARCHAR(50), @Mode NVARCHAR(50),
            @AccNo NVARCHAR(50), @Amount DECIMAL(18,2), @Fee DECIMAL(18,2), @AIT DECIMAL(18,2), @Challan NVARCHAR(100), @AITInv NVARCHAR(500), @AITFile NVARCHAR(250), @Remarks NVARCHAR(200),
            @ReceivedBy NVARCHAR(50), @ChequeNo NVARCHAR(50), @ChequeBank NVARCHAR(50), @Auto BIT = 0;

    SELECT @TC = NULLIF(j.tc, 0), @Id = NULLIF(LTRIM(RTRIM(j.paymentReceiveId)), N''), @Date = ISNULL(j.paymentReceiveDate, CAST(@Now AS DATE)), @MRNo = NULLIF(LTRIM(RTRIM(j.mrNo)), N''), @MRDate = ISNULL(j.mrDate, CAST(@Now AS DATE)),
           @CustomerID = NULLIF(LTRIM(RTRIM(j.customerId)), N''), @BillText = NULLIF(LTRIM(RTRIM(j.againstBillList)), N''), @Auto = ISNULL(j.autoAllocate, 0), @PayType = ISNULL(NULLIF(j.paymentTypeId, N''), N'01'), @Mode = ISNULL(NULLIF(j.paymentModeCode, N''), N'001'),
           @AccNo = NULLIF(LTRIM(RTRIM(j.depositedACNo)), N''), @Amount = ISNULL(j.amount, 0), @Fee = ISNULL(j.bankFeeOnlineCharge, 0), @AIT = ISNULL(j.ait, 0), @Challan = NULLIF(LTRIM(RTRIM(j.aitChallanNo)), N''),
           @AITInv = j.aitInvoiceNo, @AITFile = j.aitChallanUpload, @Remarks = j.remarks, @ReceivedBy = j.receivedby, @ChequeNo = j.chequeNo, @ChequeBank = j.bankName
    FROM OPENJSON(@PaymentJson) WITH (
        tc NUMERIC(18,0) '$.tc', paymentReceiveId NVARCHAR(50) '$.paymentReceiveId', paymentReceiveDate DATE '$.paymentReceiveDate', mrNo NVARCHAR(50) '$.mrNo', mrDate DATE '$.mrDate', customerId NVARCHAR(50) '$.customerId', againstBillList NVARCHAR(MAX) '$.againstBillList', autoAllocate BIT '$.autoAllocate', paymentTypeId NVARCHAR(50) '$.paymentTypeId', paymentModeCode NVARCHAR(50) '$.paymentModeCode',
        depositedACNo NVARCHAR(50) '$.depositedACNo', amount DECIMAL(18,2) '$.amount', bankFeeOnlineCharge DECIMAL(18,2) '$.bankFeeOnlineCharge', ait DECIMAL(18,2) '$.ait', aitChallanNo NVARCHAR(100) '$.aitChallanNo', aitInvoiceNo NVARCHAR(500) '$.aitInvoiceNo', aitChallanUpload NVARCHAR(250) '$.aitChallanUpload', remarks NVARCHAR(200) '$.remarks',
        receivedby NVARCHAR(50) '$.receivedby', chequeNo NVARCHAR(50) '$.chequeNo', bankName NVARCHAR(50) '$.bankName') j;

    IF @Action = N'SAVE'
    BEGIN
        SET @Res = N'PAYMENT_POST_' + ISNULL(@CustomerID, N'');      -- one payment at a time per customer: a bill can never be paid twice
        BEGIN TRANSACTION;
        EXEC @Lock = sp_getapplock @Resource = @Res, @LockMode = 'Exclusive', @LockOwner = 'Transaction', @LockTimeout = 15000;
        IF @Lock < 0 BEGIN ROLLBACK TRANSACTION; THROW 50010, N'Another user is receiving a payment from this customer. Try again.', 1; END
    END

    DECLARE @IsCash BIT = CASE WHEN @Mode IN (N'001', N'Cash') THEN 1 ELSE 0 END, @CustomerName NVARCHAR(300), @CustCode NVARCHAR(50), @CustAcc NVARCHAR(400), @BankCode NVARCHAR(50), @BankAcc NVARCHAR(400),
            @AdvCode NVARCHAR(50), @AdvAcc NVARCHAR(400), @TaxCode NVARCHAR(50), @TaxAcc NVARCHAR(400), @FeeCode NVARCHAR(50), @FeeAcc NVARCHAR(400), @VCode NVARCHAR(50), @VNo NVARCHAR(50), @VStatus NVARCHAR(20), @VType NVARCHAR(50),
            @Settled DECIMAL(18,2) = 0, @Advance DECIMAL(18,2) = 0, @Bills NVARCHAR(MAX), @BillCount INT = 0, @HeadBill NVARCHAR(60), @FirstBill NVARCHAR(100), @LastBill NVARCHAR(100), @Narration NVARCHAR(MAX) = N'', @TypeCode NVARCHAR(5), @OldId NVARCHAR(50), @Info NVARCHAR(200) = N'';
    SET @TypeCode = CASE WHEN @IsCash = 1 THEN N'3' ELSE N'1' END;

    IF @TC IS NOT NULL
    BEGIN
        SELECT @OldId = PaymentReceiveID FROM dbo.PaymentReceive WHERE AutoID = @TC;
        IF @OldId IS NULL SET @Err = N'This payment is not found. It may have been deleted.'; ELSE SET @Id = @OldId;
        SELECT @VCode = VoucherEntryCodeNo, @VNo = VoucherNo, @VStatus = Status, @VType = VoucherType_Code FROM dbo.fn_Acc_SourceVoucher(N'PAYMENT', @Id);
        IF @Err IS NULL AND @VStatus = N'Approved' SET @Err = N'Voucher ' + @VNo + N' of this payment is approved in accounts. The payment cannot be changed.';
    END

    IF @Err IS NULL AND @CustomerID IS NULL SET @Err = N'Select a customer from the list.';
    IF @Err IS NULL AND @Amount <= 0 SET @Err = N'Enter a payment amount greater than zero.';
    IF @Err IS NULL AND (@AIT < 0 OR @Fee < 0) SET @Err = N'AIT and bank fee cannot be negative.';
    IF @Err IS NULL AND @AIT > 0 AND @Challan IS NULL SET @Err = N'Enter the AIT Challan No. for the AIT amount.';
    IF @Err IS NULL AND @IsCash = 1 AND @Fee > 0 SET @Err = N'A cash payment has no bank fee.';
    IF @Err IS NULL AND @AIT + @Fee >= @Amount SET @Err = N'AIT and bank fee together must be less than the payment amount.';
    IF @Err IS NULL AND @Date > CAST(@Now AS DATE) SET @Err = N'Payment date cannot be in the future.';

    /* accounts: exact match only */
    IF @Err IS NULL
    BEGIN
        SELECT @CustomerName = LTRIM(RTRIM(CustomerName)) FROM dbo.Sales_Customer WHERE CustomerID = @CustomerID;
        SELECT TOP (1) @CustCode = AccCode, @CustAcc = AccName FROM dbo.vw_Acc_Account
        WHERE SubSubCode = N'10200100001' AND (KeyId = @CustomerID OR AccName = @CustomerName) ORDER BY CASE WHEN KeyId = @CustomerID THEN 0 ELSE 1 END, AccCode;
        SELECT TOP (1) @BankCode = AccCode, @BankAcc = AccName FROM dbo.vw_Acc_Account
        WHERE (AccCode = @AccNo OR KeyId = @AccNo) AND ((@IsCash = 1 AND SubSubCode IN (N'10200400001', N'10200400002')) OR (@IsCash = 0 AND SubSubCode = N'10200400003')) ORDER BY AccCode;

        IF @CustomerName IS NULL SET @Err = N'The customer is not found.';
        ELSE IF @AccNo IS NULL SET @Err = CASE WHEN @IsCash = 1 THEN N'Select the cash account.' ELSE N'Select the bank account.' END;
        ELSE IF @BankCode IS NULL SET @Err = N'The selected ' + CASE WHEN @IsCash = 1 THEN N'cash' ELSE N'bank' END + N' account is not in the Chart of Accounts.';
        ELSE IF @CustCode IS NULL SET @Err = N'Customer ' + @CustomerName + N' (' + @CustomerID + N') has no Trade Receivable account in the Chart of Accounts. Create it first.';
    END
    IF @Err IS NULL AND @AIT > 0
    BEGIN
        SELECT @TaxCode = AccCode, @TaxAcc = AccName FROM dbo.vw_Acc_Account WHERE AccCode = N'1020030000100001';
        IF @TaxCode IS NULL SET @Err = N'Advance Income Tax Payment (1020030000100001) is not in the Chart of Accounts.';
    END
    IF @Err IS NULL AND @Fee > 0
    BEGIN
        SELECT @FeeCode = AccCode, @FeeAcc = AccName FROM dbo.vw_Acc_Account WHERE AccCode = N'3030020000100001';
        IF @FeeCode IS NULL SET @Err = N'Bank Charges & Commission (3030020000100001) is not in the Chart of Accounts.';
    END

    /* bills: ticked, typed, or the oldest unpaid ones. Filled in order until the payment is used up. */
    DECLARE @In TABLE (RowNo INT IDENTITY(1,1) PRIMARY KEY, BillNo NVARCHAR(100), Asked DECIMAL(18,2), Due DECIMAL(18,2), Alloc DECIMAL(18,2));
    IF @Err IS NULL
    BEGIN
        INSERT INTO @In (BillNo, Asked)
        SELECT LTRIM(RTRIM(i.invoiceNo)), i.amount
        FROM (SELECT CAST(x.[key] AS INT) AS k, COALESCE(JSON_VALUE(x.value, '$.invoiceNo'), JSON_VALUE(x.value, '$.InvoiceNo')) AS invoiceNo,
                     CAST(COALESCE(JSON_VALUE(x.value, '$.amount'), JSON_VALUE(x.value, '$.Amount')) AS DECIMAL(18,2)) AS amount
              FROM OPENJSON(@PaymentJson, '$.invoices') x) i
        WHERE NULLIF(LTRIM(RTRIM(i.invoiceNo)), N'') IS NOT NULL ORDER BY i.k;

        IF @Auto = 1 AND NOT EXISTS (SELECT 1 FROM @In)
            INSERT INTO @In (BillNo, Due)
            SELECT u.BillNo, u.Due
            FROM (SELECT b.BillNo, b.BillDate, b.TC, SUM(ISNULL(b.BillAmount, 0) - ISNULL(b.SpecialDiscount, 0) - ISNULL(r.Received, 0)) OVER (ORDER BY b.BillDate, b.TC ROWS UNBOUNDED PRECEDING) AS Running,
                         ISNULL(b.BillAmount, 0) - ISNULL(b.SpecialDiscount, 0) - ISNULL(r.Received, 0) AS Due
                  FROM dbo.CF_BillEntry b
                  LEFT JOIN (SELECT p.InvoiceNo, SUM(p.Amount) AS Received
                             FROM dbo.PaymentReceiveDetails p INNER JOIN dbo.CF_BillEntry o ON o.BillNo = p.InvoiceNo
                             WHERE o.CustomerID = @CustomerID AND (@TC IS NULL OR p.PaymentReceiveID <> @Id) GROUP BY p.InvoiceNo) r ON r.InvoiceNo = b.BillNo
                  WHERE b.CustomerID = @CustomerID AND ISNULL(b.BillAmount, 0) - ISNULL(b.SpecialDiscount, 0) > ISNULL(r.Received, 0)) u
            WHERE u.Running - u.Due < @Amount
            ORDER BY u.BillDate, u.TC;
        ELSE IF NOT EXISTS (SELECT 1 FROM @In) AND @BillText IS NOT NULL
            INSERT INTO @In (BillNo) SELECT LTRIM(RTRIM(value)) FROM STRING_SPLIT(REPLACE(REPLACE(@BillText, NCHAR(10), N','), N';', N','), N',') WHERE LTRIM(RTRIM(REPLACE(value, NCHAR(13), N''))) <> N'';

        UPDATE i SET i.Due = b.Net - ISNULL(r.Received, 0)
        FROM @In i
        CROSS APPLY (SELECT TOP (1) ISNULL(x.BillAmount, 0) - ISNULL(x.SpecialDiscount, 0) AS Net FROM dbo.CF_BillEntry x WHERE x.BillNo = i.BillNo AND x.CustomerID = @CustomerID) b
        OUTER APPLY (SELECT SUM(p.Amount) AS Received FROM dbo.PaymentReceiveDetails p WHERE p.InvoiceNo = i.BillNo AND (@Id IS NULL OR @TC IS NULL OR p.PaymentReceiveID <> @Id)) r
        WHERE i.Due IS NULL;

        SELECT TOP (1) @Err = N'Bill ' + BillNo + N' is not a bill of ' + @CustomerName + N'.' FROM @In WHERE Due IS NULL ORDER BY RowNo;
        IF @Err IS NULL SELECT TOP (1) @Err = N'Bill ' + BillNo + N' is in the list more than once.' FROM @In GROUP BY BillNo HAVING COUNT(*) > 1;
        IF @Err IS NULL SELECT TOP (1) @Err = N'Bill ' + BillNo + N' is already fully paid.' FROM @In WHERE Due <= 0 ORDER BY RowNo;
        IF @Err IS NULL SELECT TOP (1) @Err = N'Bill ' + BillNo + N' has a due of Tk. ' + CONVERT(NVARCHAR(30), CAST(Due AS MONEY), 1) + N'. Tk. ' + CONVERT(NVARCHAR(30), CAST(Asked AS MONEY), 1) + N' cannot be set against it.' FROM @In WHERE Asked > Due ORDER BY RowNo;
        IF @Err IS NULL
        BEGIN
            UPDATE i SET i.Alloc = CASE WHEN @Amount - c.Before <= 0 THEN 0 WHEN @Amount - c.Before < ISNULL(i.Asked, i.Due) THEN @Amount - c.Before ELSE ISNULL(i.Asked, i.Due) END
            FROM @In i INNER JOIN (SELECT x.RowNo, SUM(ISNULL(x.Asked, x.Due)) OVER (ORDER BY x.RowNo ROWS UNBOUNDED PRECEDING) - ISNULL(x.Asked, x.Due) AS Before FROM @In x) c ON c.RowNo = i.RowNo;
            DELETE FROM @In WHERE Alloc <= 0;
            SELECT @Settled = ISNULL(SUM(Alloc), 0), @BillCount = COUNT(*) FROM @In;
            SET @Advance = @Amount - @Settled;
            SELECT @Bills = STRING_AGG(CAST(BillNo AS NVARCHAR(MAX)), N' / ') WITHIN GROUP (ORDER BY RowNo) FROM @In;
            SELECT TOP (1) @LastBill = BillNo FROM @In ORDER BY RowNo DESC;
            SELECT TOP (1) @FirstBill = BillNo, @HeadBill = LEFT(BillNo, 42) + CASE WHEN @BillCount > 1 THEN N' +' + CONVERT(NVARCHAR(5), @BillCount - 1) ELSE N'' END FROM @In ORDER BY RowNo;
        END
    END

    IF @Err IS NULL AND @Advance > 0
    BEGIN
        SELECT TOP (1) @AdvCode = AccCode FROM dbo.vw_Acc_Account WHERE SubSubCode = N'20301000001' AND KeyId = @CustomerID ORDER BY AccCode;
        SET @AdvAcc = N'Customer Advance - ' + @CustomerName + N' (' + @CustomerID + N')';
        IF @AdvCode IS NULL AND NOT EXISTS (SELECT 1 FROM dbo.Acc_SubsidiaryLedger WHERE SubsidiaryLedgerCodeNo = N'20301000001')
            SET @Err = N'Tk. ' + CONVERT(NVARCHAR(30), CAST(@Advance AS MONEY), 1) + N' is more than the selected bills. Customer Advance (20301000001) is not in the Chart of Accounts yet. Run ACC_Setup_CustomerAdvance.sql, or select more bills.';
    END

    /* journal and narration */
    DECLARE @J TABLE (RowNo INT IDENTITY(1,1) PRIMARY KEY, AccCode NVARCHAR(50), AccName NVARCHAR(400), Debit DECIMAL(18,2), Credit DECIMAL(18,2));
    IF @Err IS NULL
    BEGIN
        INSERT INTO @J VALUES (@BankCode, @BankAcc, @Amount - @AIT - @Fee, 0);
        IF @AIT > 0     INSERT INTO @J VALUES (@TaxCode, @TaxAcc, @AIT, 0);
        IF @Fee > 0     INSERT INTO @J VALUES (@FeeCode, @FeeAcc, @Fee, 0);
        IF @Settled > 0 INSERT INTO @J VALUES (@CustCode, @CustAcc, 0, @Settled);
        IF @Advance > 0 INSERT INTO @J VALUES (ISNULL(@AdvCode, N'(new)'), @AdvAcc, 0, @Advance);

        SET @Narration = CASE WHEN @Settled = 0 THEN N'Received advance payment from ' + @CustomerName + N' for future C&F services' 
                              /* a long list stays readable: the bills themselves are in the bill ledger and the payment */
                              WHEN @BillCount > 25 THEN N'Received payment from ' + @CustomerName + N' against ' + CONVERT(NVARCHAR(10), @BillCount) + N' bills, from ' + @FirstBill + N' to ' + @LastBill
                              ELSE N'Received payment from ' + @CustomerName + N' against ' + @Bills END
                       + CASE WHEN @AIT > 0 THEN N'; AIT deducted as per challan ' + @Challan ELSE N'' END
                       + CASE WHEN @Fee > 0 THEN N'; bank charge deducted by bank' ELSE N'' END
                       + CASE WHEN @Settled > 0 AND @Advance > 0 THEN N'; excess received as advance for future C&F services' ELSE N'' END + N'.';
    END

    IF @Action = N'PREVIEW'
    BEGIN
        SELECT CAST(CASE WHEN @Err IS NULL THEN 1 ELSE 0 END AS BIT) AS Success, ISNULL(@Err, N'') AS Message, @VCode AS VoucherEntryCodeNo, CASE WHEN @VType = @TypeCode THEN @VNo END AS VoucherNo, @Date AS VoucherDate,
               CASE WHEN @Err IS NULL THEN @Narration ELSE N'' END AS Narration, CASE WHEN @Settled = 0 THEN N'Advance' WHEN @Advance > 0 THEN N'Bills and advance' ELSE N'Bill settlement' END AS CaseText, @Id AS ReferenceNo,
               CASE WHEN @IsCash = 1 THEN N'Cash Receipt Voucher' ELSE N'Bank Receipt Voucher' END AS VoucherTypeName, @Amount AS TotalDebit, @Amount AS TotalCredit,
               @BillCount AS BillCount, CASE WHEN @BillCount > 25 THEN @FirstBill + N' to ' + @LastBill ELSE REPLACE(@Bills, N' / ', N', ') END AS Bills;
        SELECT RowNo AS SN, AccCode, AccName, Debit, Credit FROM @J WHERE @Err IS NULL ORDER BY RowNo;
        RETURN;
    END

    IF @Err IS NOT NULL
    BEGIN
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW 50010, @Err, 1;
    END

    BEGIN TRY
        DECLARE @YY NCHAR(2) = RIGHT(CONVERT(NCHAR(4), YEAR(@Now)), 2), @Last NVARCHAR(50);

        /* first advance of this customer: open the account under Customer Advance */
        IF @Advance > 0 AND @AdvCode IS NULL
        BEGIN
            SELECT @Last = MAX(GeneralLedgerCodeNo) FROM dbo.Acc_GeneralLedger WITH (UPDLOCK, HOLDLOCK) WHERE GeneralLedgerCodeNo LIKE N'20301000001[0-9][0-9][0-9][0-9][0-9]';
            SET @AdvCode = N'20301000001' + RIGHT(N'00000' + CONVERT(NVARCHAR(10), ISNULL(CONVERT(INT, RIGHT(@Last, 5)), 0) + 1), 5);
            INSERT INTO dbo.Acc_GeneralLedger (GroupLedgerCodeNo, ControlLedgerCodeNo, SubControlLedgerCodeNo, SubsidiaryLedgerCodeNo, GeneralLedgerCodeNo, GeneralLedgerName, ShortName, OpeningBalance, TrType, OpeningDate, IsActive, LUser, LDate, LIP, LMAC)
            SELECT GroupLedgerCodeNo, ControlLedgerCodeNo, SubControlLedgerCodeNo, SubsidiaryLedgerCodeNo, @AdvCode, @CustomerID, LEFT(@CustomerName, 50), 0, 'Cr', CAST(@Now AS DATE), 'Y', @UserName, @Now, @LIP, @LMAC
            FROM dbo.Acc_SubsidiaryLedger WHERE SubsidiaryLedgerCodeNo = N'20301000001';
            UPDATE @J SET AccCode = @AdvCode WHERE AccCode = N'(new)';
        END

        IF @TC IS NULL
        BEGIN
            /* numbers are given here, not when the page opens, so two users can never get the same one */
            EXEC @Lock = sp_getapplock @Resource = N'PAYMENT_RECEIVE_NUMBER', @LockMode = 'Exclusive', @LockOwner = 'Transaction', @LockTimeout = 15000;
            IF @Lock < 0 THROW 50010, N'The payment number is in use. Try again.', 1;
            SET @Last = NULL;
            SELECT @Last = MAX(PaymentReceiveID) FROM dbo.PaymentReceive WITH (UPDLOCK, HOLDLOCK) WHERE PaymentReceiveID LIKE N'PRN' + @YY + N'[0-9][0-9][0-9][0-9][0-9][0-9]';
            SET @Id = N'PRN' + @YY + RIGHT(N'000000' + CONVERT(NVARCHAR(10), ISNULL(CONVERT(INT, RIGHT(@Last, 6)), 0) + 1), 6);
            SET @Last = NULL;
            SELECT @Last = MAX(MRNo) FROM dbo.PaymentReceive WITH (UPDLOCK, HOLDLOCK) WHERE MRNo LIKE N'MRN' + @YY + N'[0-9][0-9][0-9][0-9][0-9][0-9]';
            SET @MRNo = N'MRN' + @YY + RIGHT(N'000000' + CONVERT(NVARCHAR(10), ISNULL(CONVERT(INT, RIGHT(@Last, 6)), 0) + 1), 6);

            INSERT INTO dbo.PaymentReceive
                (PaymentReceiveID, PaymentReceiveDate, MRNo, MRDate, CustomerID, AgainstBillList, PaymentTypeID, PaymentModeCode, Amount, BankFeeOnlineCharge, AIT, AITChallanNo, AITInvoiceNo, AITChallanUpload,
                 Remarks, Receivedby, DepositedACNo, ChequeNo, ChequeBank, IsChequeVerified, TransferredBank, TransferredACName, TransferredACNo, TransfterMobileNo, DepositMobileNo, LUser, LDate, LIP, LMAC, CompanyCode, EmployeeID)
            VALUES
                (@Id, @Date, @MRNo, @MRDate, @CustomerID, ISNULL(REPLACE(@Bills, N' / ', N', '), N''), @PayType, @Mode, @Amount, @Fee, @AIT, ISNULL(@Challan, N''), ISNULL(@AITInv, N''), ISNULL(@AITFile, N''),
                 ISNULL(@Remarks, N''), ISNULL(@ReceivedBy, N''), @BankCode, ISNULL(@ChequeNo, N''), ISNULL(@ChequeBank, N''), N'', N'', N'', N'', N'', N'', @UserName, @Now, @LIP, @LMAC, @CompanyCode, @EmployeeID);
            SET @TC = SCOPE_IDENTITY();
            SET @Info = N'Payment ' + @Id + N' saved.';
        END
        ELSE
        BEGIN
            UPDATE dbo.PaymentReceive
            SET PaymentReceiveDate = @Date, MRDate = @MRDate, CustomerID = @CustomerID, AgainstBillList = ISNULL(REPLACE(@Bills, N' / ', N', '), N''), PaymentTypeID = @PayType, PaymentModeCode = @Mode, Amount = @Amount,
                BankFeeOnlineCharge = @Fee, AIT = @AIT, AITChallanNo = ISNULL(@Challan, N''), AITInvoiceNo = ISNULL(@AITInv, N''), AITChallanUpload = COALESCE(NULLIF(@AITFile, N''), AITChallanUpload, N''),
                Remarks = ISNULL(@Remarks, N''), Receivedby = ISNULL(@ReceivedBy, N''), DepositedACNo = @BankCode, ModifyDate = @Now, LUser = @UserName, LIP = @LIP, LMAC = @LMAC
            WHERE AutoID = @TC;
            DELETE FROM dbo.PaymentReceiveDetails WHERE PaymentReceiveID = @Id;
            SET @Info = N'Payment ' + @Id + N' updated.';
        END

        INSERT INTO dbo.PaymentReceiveDetails (PaymentReceiveID, InvoiceNo, Amount) SELECT @Id, BillNo, Alloc FROM @In ORDER BY RowNo;

        /* cash changed to bank or back: the voucher needs a number of the other type */
        IF @VCode IS NOT NULL
        BEGIN
            DELETE FROM dbo.Acc_VoucherInvoicePaymentReceived WHERE VoucherNo = @VNo;
            IF @VType <> @TypeCode
            BEGIN
                DELETE FROM dbo.Acc_VoucherEntryDetails WHERE VoucherEntryCodeNo = @VCode;
                DELETE FROM dbo.Acc_VoucherEntry WHERE VoucherEntryCodeNo = @VCode;
                SET @VCode = NULL;
            END
        END

        DECLARE @LinesJson NVARCHAR(MAX) = (SELECT AccCode AS code, AccName AS name, Debit AS dr, Credit AS cr FROM @J ORDER BY RowNo FOR JSON PATH), @BranchCode NVARCHAR(50);
        SELECT TOP (1) @BranchCode = NULLIF(BranchCode, N'') FROM dbo.HRM_Employee WHERE EmployeeID = @EmployeeID;
        SET @BranchCode = ISNULL(@BranchCode, N'02');
        SET @HeadBill = ISNULL(@HeadBill, @Id);
        EXEC dbo.usp_Acc_SaveVoucher @VoucherCode = @VCode OUTPUT, @VoucherNo = @VNo OUTPUT, @TypeCode = @TypeCode, @Period = N'Payment Receive', @VoucherDate = @Date, @Narration = @Narration,
             @InvoiceNo = @HeadBill, @Reference = @Id, @BranchCode = @BranchCode, @CompanyCode = @CompanyCode, @EmployeeID = @EmployeeID, @User = @UserName, @LIP = @LIP, @LMAC = @LMAC, @LinesJson = @LinesJson;

        INSERT INTO dbo.Acc_VoucherInvoicePaymentReceived (VoucherNo, InvoiceNo, Amount, IsActive, LUser, LDate, LIP, LMAC)
        SELECT @VNo, BillNo, Alloc, 'Y', @UserName, @Now, @LIP, @LMAC FROM @In ORDER BY RowNo;

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH

    SELECT CAST(1 AS BIT) AS Success, @Info + N' Voucher ' + @VNo + N' posted.' AS Message, @VCode AS VoucherEntryCodeNo, @VNo AS VoucherNo, @Date AS VoucherDate, @Narration AS Narration, N'' AS CaseText, @Id AS ReferenceNo,
           CASE WHEN @IsCash = 1 THEN N'Cash Receipt Voucher' ELSE N'Bank Receipt Voucher' END AS VoucherTypeName, @Amount AS TotalDebit, @Amount AS TotalCredit;
    SELECT RowNo AS SN, AccCode, AccName, Debit, Credit FROM @J ORDER BY RowNo;
END
GO

PRINT 'usp_PaymentReceive_GetGrid';
GO
/* =====================================================================================
   usp_PaymentReceive_GetGrid
   One procedure for the three grids of Payment Receive Entry, with paging, search and sorting in SQL.
     @Grid = 'CUSTOMER'  customers with sales, due and advance
             'DUE'       unpaid bills of @CustomerId, oldest first, with totals of all of them.
                         DueBefore = due of all older bills, so the screen can show how an amount is
                         spread without loading every bill. While editing (@PaymentId) the bills of
                         that payment are included and its own amount is not counted as received
             'RECEIVED'  payments between @DateFrom and @DateTo with voucher number and status
   Due = bill amount - special discount - received.
   Result set 1: TotalCount, FilteredCount (DUE also TotalAmount, TotalDue)   2: rows of the requested page
   Safe to run multiple times.
   ===================================================================================== */
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE [dbo].[usp_PaymentReceive_GetGrid]
    @Grid       NVARCHAR(10),
    @PageNumber INT           = 1,
    @PageSize   INT           = 10,          -- -1 = all
    @SearchTerm NVARCHAR(200) = NULL,
    @SortColumn NVARCHAR(50)  = NULL,
    @SortOrder  NVARCHAR(4)   = N'desc',
    @CustomerId NVARCHAR(50)  = NULL,
    @PaymentId  NVARCHAR(50)  = NULL,
    @DateFrom   DATE          = NULL,
    @DateTo     DATE          = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET @SearchTerm = NULLIF(LTRIM(RTRIM(@SearchTerm)), N'');
    SET @CustomerId = NULLIF(LTRIM(RTRIM(@CustomerId)), N'');
    IF ISNULL(@PageNumber, 0) < 1 SET @PageNumber = 1;
    IF @PageSize IS NULL OR @PageSize = 0 SET @PageSize = 10;

    DECLARE @From NVARCHAR(200), @Where NVARCHAR(MAX) = N' 1 = 1', @Search NVARCHAR(MAX) = N'', @Order NVARCHAR(400), @Sort NVARCHAR(50) = LOWER(ISNULL(@SortColumn, N'')),
            @Dir NVARCHAR(5) = CASE WHEN LOWER(@SortOrder) = N'asc' THEN N' ASC' ELSE N' DESC' END,
            @Sql NVARCHAR(MAX), @Total INT = 0, @Filtered INT = 0, @Like NVARCHAR(420), @SearchDate DATE, @Offset INT = 0, @Dummy INT;

    CREATE TABLE #Keys (Seq INT IDENTITY(1,1) PRIMARY KEY, Id NUMERIC(18,0) NULL, CustomerID NVARCHAR(50) COLLATE DATABASE_DEFAULT NULL);
    CREATE TABLE #Cust (CustomerID NVARCHAR(50) COLLATE DATABASE_DEFAULT PRIMARY KEY);
    SET @PaymentId = ISNULL(@PaymentId, N'');
    IF @SearchTerm IS NOT NULL
    BEGIN
        SET @Like = N'%' + REPLACE(REPLACE(REPLACE(@SearchTerm, N'[', N'[[]'), N'%', N'[%]'), N'_', N'[_]') + N'%';
        SET @SearchDate = COALESCE(TRY_CONVERT(DATE, @SearchTerm, 103), TRY_CONVERT(DATE, @SearchTerm, 23));
    END

    /* ---------- due bills: read once, then one page is returned ---------- */
    IF @Grid = N'DUE'
    BEGIN
        CREATE TABLE #Due (Seq INT IDENTITY(1,1) PRIMARY KEY, BillNo NVARCHAR(100) COLLATE DATABASE_DEFAULT, BillDate DATETIME, Net DECIMAL(18,2), Received DECIMAL(18,2), DueBefore DECIMAL(18,2) NULL);
        INSERT INTO #Due (BillNo, BillDate, Net, Received)
        SELECT b.BillNo, b.BillDate, ISNULL(b.BillAmount, 0) - ISNULL(b.SpecialDiscount, 0), ISNULL(r.Received, 0)
        FROM dbo.CF_BillEntry b
        LEFT JOIN (SELECT i.InvoiceNo, SUM(i.Amount) AS Received
                   FROM dbo.PaymentReceiveDetails i INNER JOIN dbo.CF_BillEntry o ON o.BillNo = i.InvoiceNo
                   WHERE o.CustomerID = @CustomerId AND i.PaymentReceiveID <> @PaymentId GROUP BY i.InvoiceNo) r ON r.InvoiceNo = b.BillNo
        WHERE b.CustomerID = @CustomerId AND ISNULL(b.BillAmount, 0) - ISNULL(b.SpecialDiscount, 0) > ISNULL(r.Received, 0)
        ORDER BY b.BillDate, b.TC;

        UPDATE d SET d.DueBefore = s.Running - (d.Net - d.Received)
        FROM #Due d INNER JOIN (SELECT Seq, SUM(Net - Received) OVER (ORDER BY Seq ROWS UNBOUNDED PRECEDING) AS Running FROM #Due) s ON s.Seq = d.Seq;

        SELECT @Total = COUNT(*), @Filtered = COALESCE(SUM(CASE WHEN @Like IS NULL OR BillNo LIKE @Like OR CAST(BillDate AS DATE) = @SearchDate THEN 1 ELSE 0 END), 0) FROM #Due;
        IF @PageSize < 0 BEGIN SET @PageNumber = 1; SET @PageSize = @Total + 1; END
        ELSE IF @Filtered > 0 AND CAST(@PageNumber - 1 AS BIGINT) * @PageSize >= @Filtered SET @PageNumber = (@Filtered - 1) / @PageSize + 1;
        SET @Offset = (@PageNumber - 1) * @PageSize;

        SELECT @Total AS TotalCount, @Filtered AS FilteredCount, ISNULL(SUM(Net), 0) AS TotalAmount, ISNULL(SUM(Net - Received), 0) AS TotalDue FROM #Due;
        SELECT @CustomerId AS CustomerID, BillNo, CONVERT(NVARCHAR(10), BillDate, 103) AS BillDate, Net AS BillAmount, Received, Net - Received AS Due, DueBefore
        FROM #Due WHERE @Like IS NULL OR BillNo LIKE @Like OR CAST(BillDate AS DATE) = @SearchDate
        ORDER BY Seq OFFSET @Offset ROWS FETCH NEXT @PageSize ROWS ONLY;
        RETURN;
    END

    IF @Grid = N'CUSTOMER'
    BEGIN
        SET @From = N' FROM dbo.Sales_Customer x';
        IF @CustomerId IS NOT NULL SET @Where = N' x.CustomerID = @CustomerId';
        IF @Like IS NOT NULL SET @Search = N' AND (x.CustomerID LIKE @Like OR x.CustomerName LIKE @Like OR x.CustomerAddress LIKE @Like)';
        SET @Order = CASE @Sort
            WHEN N'customerid'      THEN N'x.CustomerID'
            WHEN N'customername'    THEN N'LEFT(x.CustomerName, 200)'
            WHEN N'totalsales'      THEN N'(SELECT ISNULL(SUM(ISNULL(b.BillAmount, 0) - ISNULL(b.SpecialDiscount, 0)), 0) FROM dbo.CF_BillEntry b WHERE b.CustomerID = x.CustomerID)'
            WHEN N'lastsalesdate'   THEN N'(SELECT MAX(b.BillDate) FROM dbo.CF_BillEntry b WHERE b.CustomerID = x.CustomerID)'
            WHEN N'lastpaymentdate' THEN N'(SELECT MAX(p.PaymentReceiveDate) FROM dbo.PaymentReceive p WHERE p.CustomerID = x.CustomerID)'
            WHEN N'due'             THEN N'(SELECT ISNULL(SUM(ISNULL(b.BillAmount, 0) - ISNULL(b.SpecialDiscount, 0)), 0) FROM dbo.CF_BillEntry b WHERE b.CustomerID = x.CustomerID)'
                                       + N' - (SELECT ISNULL(SUM(i.Amount), 0) FROM dbo.CF_BillEntry b INNER JOIN dbo.PaymentReceiveDetails i ON i.InvoiceNo = b.BillNo WHERE b.CustomerID = x.CustomerID)'
            ELSE N'' END;
        SET @Order = CASE WHEN @Order = N'' THEN N'x.CustomerID ASC' ELSE @Order + @Dir + N', x.CustomerID ASC' END;
    END
    ELSE
    BEGIN
        SET @From = N' FROM dbo.PaymentReceive x';
        IF @CustomerId IS NOT NULL SET @Where += N' AND x.CustomerID = @CustomerId';
        IF @DateFrom   IS NOT NULL SET @Where += N' AND x.PaymentReceiveDate >= @DateFrom';
        IF @DateTo     IS NOT NULL SET @Where += N' AND x.PaymentReceiveDate < DATEADD(DAY, 1, @DateTo)';
        IF @Like IS NOT NULL
        BEGIN
            INSERT INTO #Cust SELECT CustomerID FROM dbo.Sales_Customer WHERE CustomerName LIKE @Like;
            SET @Search = N' AND (x.PaymentReceiveID LIKE @Like OR x.MRNo LIKE @Like OR x.CustomerID IN (SELECT CustomerID FROM #Cust) OR x.AITChallanNo LIKE @Like'
                + N' OR EXISTS (SELECT 1 FROM dbo.PaymentReceiveDetails i WHERE i.PaymentReceiveID = x.PaymentReceiveID AND i.InvoiceNo LIKE @Like)'
                + N' OR EXISTS (SELECT 1 FROM dbo.Acc_VoucherEntry v WHERE v.Reference = x.PaymentReceiveID AND v.VoucherNo LIKE @Like)'
                + CASE WHEN @SearchDate IS NULL THEN N'' ELSE N' OR CAST(x.PaymentReceiveDate AS DATE) = @SearchDate' END + N')';
        END
        SET @Order = CASE @Sort
            WHEN N'paymentreceivedate' THEN N'x.PaymentReceiveDate'
            WHEN N'amount'             THEN N'x.Amount'
            WHEN N'customername'       THEN N'(SELECT TOP (1) LEFT(c.CustomerName, 200) FROM dbo.Sales_Customer c WHERE c.CustomerID = x.CustomerID)'
            WHEN N'paymentmodename'    THEN N'x.PaymentModeCode'
            ELSE N'' END;
        SET @Order = CASE WHEN @Order = N'' THEN N'x.AutoID' + @Dir ELSE @Order + @Dir + N', x.AutoID DESC' END;
    END

    DECLARE @Params NVARCHAR(500) = N'@CustomerId NVARCHAR(50), @DateFrom DATE, @DateTo DATE, @PaymentId NVARCHAR(50), @Like NVARCHAR(420), @SearchDate DATE, @Offset INT, @Fetch INT, @Cnt INT OUTPUT';

    /* ---------- counts ---------- */
    SET @Sql = N'SELECT @Cnt = COUNT(*)' + @From + N' WHERE' + @Where + N' OPTION (RECOMPILE);';
    EXEC sp_executesql @Sql, @Params, @CustomerId, @DateFrom, @DateTo, @PaymentId, @Like, @SearchDate, 0, 0, @Total OUTPUT;
    SET @Filtered = @Total;
    IF @Search <> N'' AND @Total > 0
    BEGIN
        SET @Sql = N'SELECT @Cnt = COUNT(*)' + @From + N' WHERE' + @Where + @Search + N' OPTION (RECOMPILE);';
        EXEC sp_executesql @Sql, @Params, @CustomerId, @DateFrom, @DateTo, @PaymentId, @Like, @SearchDate, 0, 0, @Filtered OUTPUT;
    END

    /* ---------- keys of the page only ---------- */
    IF @Filtered > 0
    BEGIN
        IF @PageSize < 0 BEGIN SET @PageNumber = 1; SET @PageSize = @Filtered; END
        ELSE IF CAST(@PageNumber - 1 AS BIGINT) * @PageSize >= @Filtered SET @PageNumber = (@Filtered - 1) / @PageSize + 1;
        SET @Offset = (@PageNumber - 1) * @PageSize;
        SET @Sql = N'INSERT INTO #Keys (' + CASE @Grid WHEN N'CUSTOMER' THEN N'CustomerID) SELECT x.CustomerID' ELSE N'Id) SELECT x.AutoID' END + @From + N' WHERE' + @Where + @Search
                 + N' ORDER BY ' + @Order + N' OFFSET @Offset ROWS FETCH NEXT @Fetch ROWS ONLY OPTION (RECOMPILE);';
        EXEC sp_executesql @Sql, @Params, @CustomerId, @DateFrom, @DateTo, @PaymentId, @Like, @SearchDate, @Offset, @PageSize, @Dummy OUTPUT;
    END

    SELECT @Total AS TotalCount, @Filtered AS FilteredCount;

    IF @Grid = N'CUSTOMER'
        SELECT c.CustomerID, c.CustomerName, c.CustomerAddress, ISNULL(b.Total, 0) AS TotalSales, ISNULL(b.Total, 0) - ISNULL(r.Received, 0) AS Due,
               ISNULL(p.Paid, 0) - ISNULL(q.Used, 0) AS Advance,
               lb.Amount AS LastSalesAmount, CONVERT(NVARCHAR(10), lb.BillDate, 103) AS LastSalesDate, lp.Amount AS LastPaymentAmount, CONVERT(NVARCHAR(10), lp.PaymentReceiveDate, 103) AS LastPaymentDate
        FROM #Keys k
        INNER JOIN dbo.Sales_Customer c ON c.CustomerID = k.CustomerID
        OUTER APPLY (SELECT SUM(ISNULL(i.BillAmount, 0) - ISNULL(i.SpecialDiscount, 0)) AS Total FROM dbo.CF_BillEntry i WHERE i.CustomerID = c.CustomerID) b
        OUTER APPLY (SELECT SUM(i.Amount) AS Received FROM dbo.CF_BillEntry o INNER JOIN dbo.PaymentReceiveDetails i ON i.InvoiceNo = o.BillNo WHERE o.CustomerID = c.CustomerID) r
        OUTER APPLY (SELECT SUM(i.Amount) AS Paid FROM dbo.PaymentReceive i WHERE i.CustomerID = c.CustomerID) p
        OUTER APPLY (SELECT SUM(i.Amount) AS Used FROM dbo.PaymentReceive o INNER JOIN dbo.PaymentReceiveDetails i ON i.PaymentReceiveID = o.PaymentReceiveID WHERE o.CustomerID = c.CustomerID) q
        OUTER APPLY (SELECT TOP (1) ISNULL(i.BillAmount, 0) - ISNULL(i.SpecialDiscount, 0) AS Amount, i.BillDate FROM dbo.CF_BillEntry i WHERE i.CustomerID = c.CustomerID ORDER BY i.BillDate DESC, i.TC DESC) lb
        OUTER APPLY (SELECT TOP (1) i.Amount, i.PaymentReceiveDate FROM dbo.PaymentReceive i WHERE i.CustomerID = c.CustomerID ORDER BY i.PaymentReceiveDate DESC, i.AutoID DESC) lp
        ORDER BY k.Seq;
    ELSE
        SELECT p.PaymentReceiveID, CONVERT(NVARCHAR(10), p.PaymentReceiveDate, 103) AS PaymentReceiveDate, p.CustomerID, c.CustomerName, p.Amount, ISNULL(p.BankFeeOnlineCharge, 0) AS BankCharge, ISNULL(p.AIT, 0) AS AIT,
               p.AITChallanNo, p.AITInvoiceNo, p.AITChallanUpload, m.PaymentModeName, COALESCE(d.Bills, NULLIF(p.AgainstBillList, N''), N'') AS BillList,
               COALESCE(NULLIF(LTRIM(RTRIM(ISNULL(e.FirstName, N'') + N' ' + ISNULL(e.LastName, N''))), N''), p.Receivedby) AS Receivedby,
               v.VoucherNo, ISNULL(v.Status, N'') AS Status
        FROM #Keys k
        INNER JOIN dbo.PaymentReceive p ON p.AutoID = k.Id
        OUTER APPLY (SELECT TOP (1) i.CustomerName FROM dbo.Sales_Customer i WHERE i.CustomerID = p.CustomerID) c
        OUTER APPLY (SELECT TOP (1) i.PaymentModeName FROM dbo.Sales_Def_PaymentMode i WHERE i.PaymentModeID = p.PaymentModeCode) m
        OUTER APPLY (SELECT TOP (1) i.FirstName, i.LastName FROM dbo.HRM_Employee i WHERE i.EmployeeID = p.Receivedby) e
        OUTER APPLY (SELECT STRING_AGG(CAST(i.InvoiceNo AS NVARCHAR(MAX)), N', ') AS Bills FROM dbo.PaymentReceiveDetails i WHERE i.PaymentReceiveID = p.PaymentReceiveID) d
        OUTER APPLY dbo.fn_Acc_SourceVoucher(N'PAYMENT', p.PaymentReceiveID) v
        ORDER BY k.Seq;
END
GO

PRINT 'Rpt_proc_VoucherReport';
GO
/* =====================================================================================
   Rpt_proc_VoucherReport
   One report procedure for Bill Entry and Payment Receive.
     @ReportType = 'VOUCHER'  voucher(s): JV view and printable Voucher Report
                   'LEDGER'   bill ledger: the bill, every payment against it and the balance
     @Source     = 'BILL' (bill numbers) or 'PAYMENT' (payment receive numbers)
     @KeysJson   = ["no","no"]
   Result set 1: company   2: vouchers   3: voucher lines or ledger lines
   Safe to run multiple times.
   ===================================================================================== */
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE [dbo].[Rpt_proc_VoucherReport]
    @ReportType NVARCHAR(10) = N'VOUCHER',
    @Source     NVARCHAR(10),
    @KeysJson   NVARCHAR(MAX)
AS
BEGIN
    SET NOCOUNT ON;

    CREATE TABLE #V (KeyNo NVARCHAR(50) COLLATE DATABASE_DEFAULT PRIMARY KEY, VoucherEntryCodeNo NVARCHAR(50) COLLATE DATABASE_DEFAULT, VoucherNo NVARCHAR(50) COLLATE DATABASE_DEFAULT, VoucherDate DATETIME,
                     Narration NVARCHAR(MAX) COLLATE DATABASE_DEFAULT, Status NVARCHAR(20) COLLATE DATABASE_DEFAULT, ApprovedBy NVARCHAR(50) COLLATE DATABASE_DEFAULT, LUser NVARCHAR(100) COLLATE DATABASE_DEFAULT,
                     CompanyCode NVARCHAR(50) COLLATE DATABASE_DEFAULT, TypeCode NVARCHAR(50) COLLATE DATABASE_DEFAULT, JobNo NVARCHAR(50) COLLATE DATABASE_DEFAULT, CustomerID NVARCHAR(50) COLLATE DATABASE_DEFAULT,
                     Mode NVARCHAR(100) COLLATE DATABASE_DEFAULT);
    INSERT INTO #V
    SELECT i.KeyNo, v.VoucherEntryCodeNo, v.VoucherNo, v.VoucherDate, v.Narration, v.Status, v.ApprovedBy, LTRIM(RTRIM(v.LUser)), COALESCE(NULLIF(v.Main_CompanyCode, N''), v.CompanyCode), v.VoucherType_Code,
           b.JobNo, COALESCE(b.CustomerID, p.CustomerID), COALESCE(t.ExpenseType, m.PaymentModeName)
    FROM (SELECT DISTINCT LEFT(LTRIM(RTRIM([value])), 50) AS KeyNo FROM OPENJSON(@KeysJson) WHERE LTRIM(RTRIM([value])) <> N'') i
    CROSS APPLY dbo.fn_Acc_SourceVoucher(@Source, i.KeyNo) v
    OUTER APPLY (SELECT TOP (1) x.JobNo, x.CustomerID, x.ExpenseTypeID FROM dbo.CF_BillEntry x WHERE @Source = N'BILL' AND x.BillNo = i.KeyNo) b
    OUTER APPLY (SELECT TOP (1) x.CustomerID, x.PaymentModeCode FROM dbo.PaymentReceive x WHERE @Source = N'PAYMENT' AND x.PaymentReceiveID = i.KeyNo) p
    OUTER APPLY (SELECT TOP (1) x.ExpenseType FROM dbo.CF_Def_ExpenseType x WHERE x.ExpenseTypeID = b.ExpenseTypeID) t
    OUTER APPLY (SELECT TOP (1) x.PaymentModeName FROM dbo.Sales_Def_PaymentMode x WHERE x.PaymentModeID = p.PaymentModeCode) m;

    /* 1. company */
    SELECT TOP (1) c.CompanyName, c.Address1 AS Address, c.Phone1 AS Phone, c.Email
    FROM dbo.Core_Company c ORDER BY CASE WHEN c.CompanyCode = (SELECT TOP (1) CompanyCode FROM #V) THEN 0 ELSE 1 END, c.CompanyCode;

    /* 2. vouchers */
    SELECT v.VoucherEntryCodeNo, v.VoucherNo, v.VoucherDate, v.Narration, v.KeyNo AS ReferenceNo, v.JobNo, c.CustomerName, v.Mode AS ShipmentMode,
           CASE v.TypeCode WHEN N'1' THEN N'Bank Receipt Voucher' WHEN N'3' THEN N'Cash Receipt Voucher' ELSE N'Journal Voucher' END AS VoucherTypeName,
           CASE WHEN v.Status = N'Approved' THEN N'Approved' ELSE N'Pending approval' END AS Status,
           COALESCE(NULLIF(LTRIM(RTRIM(ISNULL(p.FirstName, N'') + N' ' + ISNULL(p.LastName, N''))), N''), v.LUser) AS PreparedBy,
           CASE WHEN v.Status = N'Approved' THEN COALESCE(NULLIF(LTRIM(RTRIM(ISNULL(a.FirstName, N'') + N' ' + ISNULL(a.LastName, N''))), N''), v.ApprovedBy) END AS ApprovedByName,
           s.TotalDebit, s.TotalCredit
    FROM #V v
    OUTER APPLY (SELECT TOP (1) i.CustomerName FROM dbo.Sales_Customer i WHERE i.CustomerID = v.CustomerID) c
    OUTER APPLY (SELECT TOP (1) i.FirstName, i.LastName FROM dbo.Core_UserInfo i WHERE i.username = v.LUser) p
    OUTER APPLY (SELECT TOP (1) i.FirstName, i.LastName FROM dbo.Core_UserInfo i WHERE i.username = v.ApprovedBy) a
    OUTER APPLY (SELECT SUM(i.DebitAmount) AS TotalDebit, SUM(i.CreditAmount) AS TotalCredit FROM dbo.Acc_VoucherEntryDetails i WHERE i.VoucherEntryCodeNo = v.VoucherEntryCodeNo) s
    ORDER BY v.VoucherDate, v.VoucherNo;

    /* 3a. voucher lines */
    IF @ReportType = N'VOUCHER'
        SELECT v.VoucherEntryCodeNo, ROW_NUMBER() OVER (PARTITION BY v.VoucherEntryCodeNo ORDER BY CASE WHEN x.DebitAmount > 0 THEN 0 ELSE 1 END, x.autoId) AS SN, x.AccCode, COALESCE(NULLIF(x.Description, N''), g.AccName) AS AccName,
               ISNULL(x.DebitAmount, 0) AS Debit, ISNULL(x.CreditAmount, 0) AS Credit
        FROM #V v
        INNER JOIN dbo.Acc_VoucherEntryDetails x ON x.VoucherEntryCodeNo = v.VoucherEntryCodeNo
        LEFT JOIN dbo.vw_Acc_Account g ON g.AccCode = x.AccCode
        ORDER BY v.VoucherEntryCodeNo, CASE WHEN x.DebitAmount > 0 THEN 0 ELSE 1 END, x.autoId;     -- debit entries first

    /* 3b. bill ledger, grouped by bill; an advance is its own group */
    ELSE
    BEGIN
        DECLARE @Bill TABLE (BillNo NVARCHAR(50) PRIMARY KEY);
        IF @Source = N'BILL' INSERT INTO @Bill SELECT KeyNo FROM #V;
        ELSE INSERT INTO @Bill SELECT DISTINCT d.InvoiceNo FROM #V v INNER JOIN dbo.PaymentReceiveDetails d ON d.PaymentReceiveID = v.KeyNo;

        SELECT q.AccCode, q.AccName, q.VoucherDate, q.VoucherNo, q.Narration, q.CounterHead, q.Debit, q.Credit,
               SUM(q.Debit - q.Credit) OVER (PARTITION BY q.AccCode ORDER BY q.Ord, q.VoucherDate, q.Id ROWS UNBOUNDED PRECEDING) AS Balance
        FROM (
            SELECT b.BillNo AS AccCode, CAST(N'Trade Receivable' AS NVARCHAR(100)) AS AccName, b.BillDate AS VoucherDate, v.VoucherNo, v.Narration, CAST(N'C&F Revenue' AS NVARCHAR(200)) AS CounterHead,
                   ISNULL(b.BillAmount, 0) - ISNULL(b.SpecialDiscount, 0) AS Debit, CAST(0 AS DECIMAL(18,2)) AS Credit, 0 AS Ord, b.TC AS Id
            FROM @Bill i INNER JOIN dbo.CF_BillEntry b ON b.BillNo = i.BillNo
            OUTER APPLY dbo.fn_Acc_SourceVoucher(N'BILL', b.BillNo) v
            UNION ALL
            SELECT d.InvoiceNo, N'Trade Receivable', p.PaymentReceiveDate, v.VoucherNo, v.Narration, N'Payment ' + p.PaymentReceiveID, 0, d.Amount, 1, p.AutoID
            FROM @Bill i INNER JOIN dbo.PaymentReceiveDetails d ON d.InvoiceNo = i.BillNo
            INNER JOIN dbo.PaymentReceive p ON p.PaymentReceiveID = d.PaymentReceiveID
            OUTER APPLY dbo.fn_Acc_SourceVoucher(N'PAYMENT', p.PaymentReceiveID) v
            UNION ALL
            SELECT v.KeyNo, N'Customer Advance', p.PaymentReceiveDate, v.VoucherNo, v.Narration, m.PaymentModeName, 0, p.Amount - ISNULL(u.Used, 0), 2, p.AutoID
            FROM #V v INNER JOIN dbo.PaymentReceive p ON p.PaymentReceiveID = v.KeyNo AND @Source = N'PAYMENT'
            OUTER APPLY (SELECT SUM(d.Amount) AS Used FROM dbo.PaymentReceiveDetails d WHERE d.PaymentReceiveID = p.PaymentReceiveID) u
            OUTER APPLY (SELECT TOP (1) x.PaymentModeName FROM dbo.Sales_Def_PaymentMode x WHERE x.PaymentModeID = p.PaymentModeCode) m
            WHERE p.Amount - ISNULL(u.Used, 0) > 0
        ) q
        ORDER BY CASE WHEN q.Ord = 2 THEN 1 ELSE 0 END, q.AccCode, q.Ord, q.VoucherDate, q.Id;
    END
END
GO

PRINT 'Rpt_proc_TrialBalanceReportF2';
GO
/* =====================================================================================
   Rpt_proc_TrialBalanceReportF2
   Trial Balance: group, control, sub-control, subsidiary and general ledger, then the Grand Total.
   Also the source of the dashboard Trial Balance tab.
   Reads posted vouchers through fn_Acc_Balance, the same source as every other accounts report.
   Result columns are unchanged, so the screens, PDF and Excel keep working.
   Safe to run multiple times.
   ===================================================================================== */
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE [dbo].[Rpt_proc_TrialBalanceReportF2]
    @Main_CompanyCode NVARCHAR(50) = NULL,
    @BranchCode       NVARCHAR(50) = NULL,
    @FromDate         DATETIME     = NULL,
    @ToDate           DATETIME     = NULL
AS
BEGIN
    SET NOCOUNT ON;

    IF @ToDate IS NULL SET @ToDate = CAST(GETDATE() AS DATE);
    IF @FromDate IS NULL SET @FromDate = DATEADD(MONTH, -3, CAST(@ToDate AS DATE));
    SET @BranchCode = LTRIM(RTRIM(ISNULL(@BranchCode, N'')));
    IF @BranchCode IN (N'All', N'0') SET @BranchCode = N'';

    CREATE TABLE #B (AccCode NVARCHAR(50) COLLATE DATABASE_DEFAULT PRIMARY KEY, OpNet DECIMAL(18,2), PerDr DECIMAL(18,2), PerCr DECIMAL(18,2));
    INSERT INTO #B SELECT AccCode, OpNet, PerDr, PerCr FROM dbo.fn_Acc_Balance(@Main_CompanyCode, @BranchCode, @FromDate, @ToDate) OPTION (RECOMPILE);

    /* accounts with their parents; an account missing in the Chart of Accounts is kept and placed by its code */
    CREATE TABLE #L (Code NVARCHAR(50) COLLATE DATABASE_DEFAULT PRIMARY KEY, Name NVARCHAR(400) COLLATE DATABASE_DEFAULT, G NVARCHAR(50) COLLATE DATABASE_DEFAULT, GN NVARCHAR(250) COLLATE DATABASE_DEFAULT,
                     C NVARCHAR(50) COLLATE DATABASE_DEFAULT, CN NVARCHAR(250) COLLATE DATABASE_DEFAULT, S NVARCHAR(50) COLLATE DATABASE_DEFAULT, SN NVARCHAR(250) COLLATE DATABASE_DEFAULT,
                     SS NVARCHAR(50) COLLATE DATABASE_DEFAULT, SSN NVARCHAR(250) COLLATE DATABASE_DEFAULT, Op DECIMAL(18,2), Dr DECIMAL(18,2), Cr DECIMAL(18,2));
    INSERT INTO #L
    SELECT b.AccCode, ISNULL(a.AccName, b.AccCode + N' (not in Chart of Accounts)'), COALESCE(a.GroupCode, LEFT(b.AccCode, 1)), COALESCE(a.GroupName, N'Group ' + LEFT(b.AccCode, 1)),
           COALESCE(a.ControlCode, LEFT(b.AccCode, 3)), COALESCE(a.ControlName, N'Control ' + LEFT(b.AccCode, 3)), COALESCE(a.SubCode, LEFT(b.AccCode, 6)), COALESCE(a.SubName, N'Sub-Control ' + LEFT(b.AccCode, 6)),
           COALESCE(a.SubSubCode, LEFT(b.AccCode, 11)), COALESCE(a.SubSubName, N'Subsidiary ' + LEFT(b.AccCode, 11)), b.OpNet, b.PerDr, b.PerCr
    FROM #B b LEFT JOIN dbo.vw_Acc_Account a ON a.AccCode = b.AccCode
    WHERE b.OpNet <> 0 OR b.PerDr <> 0 OR b.PerCr <> 0;

    CREATE TABLE #Out ([Level] INT, Code NVARCHAR(50), ParticularName NVARCHAR(400), Particulars NVARCHAR(460), ParentCode NVARCHAR(50),
                       OpeningDebit DECIMAL(18,2), OpeningCredit DECIMAL(18,2), PeriodDebit DECIMAL(18,2), PeriodCredit DECIMAL(18,2), ClosingDebit DECIMAL(18,2), ClosingCredit DECIMAL(18,2),
                       K1 NVARCHAR(50), K2 NVARCHAR(50), K3 NVARCHAR(50), K4 NVARCHAR(50), K5 NVARCHAR(50));
    INSERT INTO #Out
    SELECT 1, G, MAX(GN), G + N' - ' + MAX(GN), NULL,
           CASE WHEN SUM(Op) > 0 THEN SUM(Op) ELSE 0 END, CASE WHEN SUM(Op) < 0 THEN -SUM(Op) ELSE 0 END, SUM(Dr), SUM(Cr),
           CASE WHEN SUM(Op + Dr - Cr) > 0 THEN SUM(Op + Dr - Cr) ELSE 0 END, CASE WHEN SUM(Op + Dr - Cr) < 0 THEN -SUM(Op + Dr - Cr) ELSE 0 END, G, N'', N'', N'', N''
    FROM #L GROUP BY G
    UNION ALL
    SELECT 2, C, MAX(CN), C + N' - ' + MAX(CN), G,
           CASE WHEN SUM(Op) > 0 THEN SUM(Op) ELSE 0 END, CASE WHEN SUM(Op) < 0 THEN -SUM(Op) ELSE 0 END, SUM(Dr), SUM(Cr),
           CASE WHEN SUM(Op + Dr - Cr) > 0 THEN SUM(Op + Dr - Cr) ELSE 0 END, CASE WHEN SUM(Op + Dr - Cr) < 0 THEN -SUM(Op + Dr - Cr) ELSE 0 END, G, C, N'', N'', N''
    FROM #L GROUP BY G, C
    UNION ALL
    SELECT 3, S, MAX(SN), S + N' - ' + MAX(SN), C,
           CASE WHEN SUM(Op) > 0 THEN SUM(Op) ELSE 0 END, CASE WHEN SUM(Op) < 0 THEN -SUM(Op) ELSE 0 END, SUM(Dr), SUM(Cr),
           CASE WHEN SUM(Op + Dr - Cr) > 0 THEN SUM(Op + Dr - Cr) ELSE 0 END, CASE WHEN SUM(Op + Dr - Cr) < 0 THEN -SUM(Op + Dr - Cr) ELSE 0 END, G, C, S, N'', N''
    FROM #L GROUP BY G, C, S
    UNION ALL
    SELECT 4, SS, MAX(SSN), SS + N' - ' + MAX(SSN), S,
           CASE WHEN SUM(Op) > 0 THEN SUM(Op) ELSE 0 END, CASE WHEN SUM(Op) < 0 THEN -SUM(Op) ELSE 0 END, SUM(Dr), SUM(Cr),
           CASE WHEN SUM(Op + Dr - Cr) > 0 THEN SUM(Op + Dr - Cr) ELSE 0 END, CASE WHEN SUM(Op + Dr - Cr) < 0 THEN -SUM(Op + Dr - Cr) ELSE 0 END, G, C, S, SS, N''
    FROM #L GROUP BY G, C, S, SS
    UNION ALL
    SELECT 5, Code, MAX(Name), Code + N' - ' + MAX(Name), SS,
           CASE WHEN SUM(Op) > 0 THEN SUM(Op) ELSE 0 END, CASE WHEN SUM(Op) < 0 THEN -SUM(Op) ELSE 0 END, SUM(Dr), SUM(Cr),
           CASE WHEN SUM(Op + Dr - Cr) > 0 THEN SUM(Op + Dr - Cr) ELSE 0 END, CASE WHEN SUM(Op + Dr - Cr) < 0 THEN -SUM(Op + Dr - Cr) ELSE 0 END, G, C, S, SS, Code
    FROM #L GROUP BY G, C, S, SS, Code;

    INSERT INTO #Out
    SELECT 0, N'', N'Grand Total', N'Grand Total', NULL, ISNULL(SUM(OpeningDebit), 0), ISNULL(SUM(OpeningCredit), 0), ISNULL(SUM(PeriodDebit), 0), ISNULL(SUM(PeriodCredit), 0), ISNULL(SUM(ClosingDebit), 0), ISNULL(SUM(ClosingCredit), 0),
           N'~', N'~', N'~', N'~', N'~'
    FROM #Out WHERE [Level] = 1;

    SELECT [Level], Code, LEFT(ParticularName, 250) AS ParticularName, LEFT(Particulars, 320) AS Particulars, ParentCode, OpeningDebit, OpeningCredit, PeriodDebit, PeriodCredit, ClosingDebit, ClosingCredit, @BranchCode AS BranchCode
    FROM #Out ORDER BY CASE WHEN [Level] = 0 THEN 1 ELSE 0 END, K1, K2, K3, K4, K5, [Level];
END
GO

PRINT 'Rpt_proc_IncomeStatementReportF2';
GO
/* =====================================================================================
   Rpt_proc_IncomeStatementReportF2
   Income Statement: income, expenses and the net surplus or deficit of the period.
   Also the source of the dashboard Income Statement tab.
   Reads posted vouchers through fn_Acc_Balance, the same source as every other accounts report.
   Result columns are unchanged, so the screens, PDF and Excel keep working.
   Safe to run multiple times.
   ===================================================================================== */
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE [dbo].[Rpt_proc_IncomeStatementReportF2]
    @Main_CompanyCode NVARCHAR(50) = NULL,
    @BranchCode       NVARCHAR(50) = NULL,
    @FromDate         DATETIME     = NULL,
    @ToDate           DATETIME     = NULL
AS
BEGIN
    SET NOCOUNT ON;

    IF @ToDate IS NULL SET @ToDate = CAST(GETDATE() AS DATE);
    IF @FromDate IS NULL SET @FromDate = DATEADD(MONTH, -3, CAST(@ToDate AS DATE));
    SET @BranchCode = LTRIM(RTRIM(ISNULL(@BranchCode, N'')));
    IF @BranchCode IN (N'All', N'0') SET @BranchCode = N'';

    CREATE TABLE #B (AccCode NVARCHAR(50) COLLATE DATABASE_DEFAULT PRIMARY KEY, OpNet DECIMAL(18,2), PerDr DECIMAL(18,2), PerCr DECIMAL(18,2));
    INSERT INTO #B SELECT AccCode, OpNet, PerDr, PerCr FROM dbo.fn_Acc_Balance(@Main_CompanyCode, @BranchCode, @FromDate, @ToDate) OPTION (RECOMPILE);

    /* accounts with their parents; an account missing in the Chart of Accounts is kept and placed by its code */
    CREATE TABLE #L (Code NVARCHAR(50) COLLATE DATABASE_DEFAULT PRIMARY KEY, Name NVARCHAR(400) COLLATE DATABASE_DEFAULT, G NVARCHAR(50) COLLATE DATABASE_DEFAULT, GN NVARCHAR(250) COLLATE DATABASE_DEFAULT,
                     C NVARCHAR(50) COLLATE DATABASE_DEFAULT, CN NVARCHAR(250) COLLATE DATABASE_DEFAULT, S NVARCHAR(50) COLLATE DATABASE_DEFAULT, SN NVARCHAR(250) COLLATE DATABASE_DEFAULT,
                     SS NVARCHAR(50) COLLATE DATABASE_DEFAULT, SSN NVARCHAR(250) COLLATE DATABASE_DEFAULT, Op DECIMAL(18,2), Dr DECIMAL(18,2), Cr DECIMAL(18,2));
    INSERT INTO #L
    SELECT b.AccCode, ISNULL(a.AccName, b.AccCode + N' (not in Chart of Accounts)'), COALESCE(a.GroupCode, LEFT(b.AccCode, 1)), COALESCE(a.GroupName, N'Group ' + LEFT(b.AccCode, 1)),
           COALESCE(a.ControlCode, LEFT(b.AccCode, 3)), COALESCE(a.ControlName, N'Control ' + LEFT(b.AccCode, 3)), COALESCE(a.SubCode, LEFT(b.AccCode, 6)), COALESCE(a.SubName, N'Sub-Control ' + LEFT(b.AccCode, 6)),
           COALESCE(a.SubSubCode, LEFT(b.AccCode, 11)), COALESCE(a.SubSubName, N'Subsidiary ' + LEFT(b.AccCode, 11)), b.OpNet, b.PerDr, b.PerCr
    FROM #B b LEFT JOIN dbo.vw_Acc_Account a ON a.AccCode = b.AccCode
    WHERE LEFT(COALESCE(a.GroupCode, b.AccCode), 1) IN (N'3', N'4') AND b.PerDr <> b.PerCr;

    CREATE TABLE #Out ([Level] INT, Code NVARCHAR(50), Name NVARCHAR(400), Particulars NVARCHAR(460), ParentCode NVARCHAR(50), Section NVARCHAR(20), Debit DECIMAL(18,2), Credit DECIMAL(18,2), Amount DECIMAL(18,2), IsTotal BIT,
                       K0 INT, K1 NVARCHAR(50), K2 NVARCHAR(50), K3 NVARCHAR(50));

    /* income = credit - debit, expense = debit - credit */
    INSERT INTO #Out
    SELECT q.Lv, q.Code, q.Name, q.Code + N' - ' + q.Name, q.Parent, CASE q.Sec WHEN 1 THEN N'Income' ELSE N'Expense' END, q.Dr, q.Cr, CASE q.Sec WHEN 1 THEN q.Cr - q.Dr ELSE q.Dr - q.Cr END, 0, q.Sec, q.K1, q.K2, q.K3
    FROM (
        SELECT 2 AS Lv, C AS Code, MAX(CN) AS Name, CAST(NULL AS NVARCHAR(50)) AS Parent, SUM(Dr) AS Dr, SUM(Cr) AS Cr, CASE WHEN LEFT(G, 1) = N'4' THEN 1 ELSE 3 END AS Sec, C AS K1, N'' AS K2, N'' AS K3 FROM #L GROUP BY G, C
        UNION ALL
        SELECT 3, S, MAX(SN), C, SUM(Dr), SUM(Cr), CASE WHEN LEFT(G, 1) = N'4' THEN 1 ELSE 3 END, C, S, N'' FROM #L GROUP BY G, C, S
        UNION ALL
        SELECT 5, Code, Name, S, Dr, Cr, CASE WHEN LEFT(G, 1) = N'4' THEN 1 ELSE 3 END, C, S, Code FROM #L
    ) q;

    DECLARE @InDr DECIMAL(18,2), @InCr DECIMAL(18,2), @ExDr DECIMAL(18,2), @ExCr DECIMAL(18,2), @Net DECIMAL(18,2), @NetName NVARCHAR(60);
    SELECT @InDr = ISNULL(SUM(CASE WHEN LEFT(G, 1) = N'4' THEN Dr END), 0), @InCr = ISNULL(SUM(CASE WHEN LEFT(G, 1) = N'4' THEN Cr END), 0),
           @ExDr = ISNULL(SUM(CASE WHEN LEFT(G, 1) = N'3' THEN Dr END), 0), @ExCr = ISNULL(SUM(CASE WHEN LEFT(G, 1) = N'3' THEN Cr END), 0) FROM #L;
    SET @Net = (@InCr - @InDr) - (@ExDr - @ExCr);
    SET @NetName = CASE WHEN @Net >= 0 THEN N'Net Surplus for the period' ELSE N'Net Deficit for the period' END;

    INSERT INTO #Out VALUES
        (1, N'', N'Income',         N'Income',         NULL, N'Income',  0, 0, 0, 0, 0, N'', N'', N''),
        (1, N'', N'Total Income',   N'Total Income',   NULL, N'Income',  @InDr, @InCr, @InCr - @InDr, 1, 2, N'', N'', N''),
        (1, N'', N'Expenses',       N'Expenses',       NULL, N'Expense', 0, 0, 0, 0, 3, N'', N'', N''),
        (1, N'', N'Total Expenses', N'Total Expenses', NULL, N'Expense', @ExDr, @ExCr, @ExDr - @ExCr, 1, 4, N'', N'', N''),
        (1, N'', @NetName,          @NetName,          NULL, N'Net',     0, 0, @Net, 1, 5, N'', N'', N'');

    SELECT [Level], Code, LEFT(Name, 250) AS ParticularName, LEFT(Particulars, 320) AS Particulars, ParentCode, Section, Debit, Credit, Amount, IsTotal, @BranchCode AS BranchCode
    FROM #Out ORDER BY K0, K1, K2, K3, [Level];
END
GO

PRINT 'Rpt_proc_BalanceSheetReportF2';
GO
/* =====================================================================================
   Rpt_proc_BalanceSheetReportF2
   Balance Sheet at @ToDate. Profit before @FromDate is 'Retained surplus brought forward';
   profit of the period is 'Current period surplus / (deficit)' and equals the Income Statement.
   If opening balances or vouchers do not balance, the two totals differ and the screen shows
   'Difference' with the amount. It is no longer hidden inside Retained Earnings.
   Also the source of the dashboard Balance Sheet tab.
   Reads posted vouchers through fn_Acc_Balance, the same source as every other accounts report.
   Result columns are unchanged, so the screens, PDF and Excel keep working.
   Safe to run multiple times.
   ===================================================================================== */
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE [dbo].[Rpt_proc_BalanceSheetReportF2]
    @Main_CompanyCode NVARCHAR(50) = NULL,
    @BranchCode       NVARCHAR(50) = NULL,
    @FromDate         DATETIME     = NULL,
    @ToDate           DATETIME     = NULL
AS
BEGIN
    SET NOCOUNT ON;

    IF @ToDate IS NULL SET @ToDate = CAST(GETDATE() AS DATE);
    IF @FromDate IS NULL SET @FromDate = DATEADD(MONTH, -3, CAST(@ToDate AS DATE));
    SET @BranchCode = LTRIM(RTRIM(ISNULL(@BranchCode, N'')));
    IF @BranchCode IN (N'All', N'0') SET @BranchCode = N'';

    CREATE TABLE #B (AccCode NVARCHAR(50) COLLATE DATABASE_DEFAULT PRIMARY KEY, OpNet DECIMAL(18,2), PerDr DECIMAL(18,2), PerCr DECIMAL(18,2));
    INSERT INTO #B SELECT AccCode, OpNet, PerDr, PerCr FROM dbo.fn_Acc_Balance(@Main_CompanyCode, @BranchCode, @FromDate, @ToDate) OPTION (RECOMPILE);

    /* accounts with their parents; an account missing in the Chart of Accounts is kept and placed by its code */
    CREATE TABLE #L (Code NVARCHAR(50) COLLATE DATABASE_DEFAULT PRIMARY KEY, Name NVARCHAR(400) COLLATE DATABASE_DEFAULT, G NVARCHAR(50) COLLATE DATABASE_DEFAULT, GN NVARCHAR(250) COLLATE DATABASE_DEFAULT,
                     C NVARCHAR(50) COLLATE DATABASE_DEFAULT, CN NVARCHAR(250) COLLATE DATABASE_DEFAULT, S NVARCHAR(50) COLLATE DATABASE_DEFAULT, SN NVARCHAR(250) COLLATE DATABASE_DEFAULT,
                     SS NVARCHAR(50) COLLATE DATABASE_DEFAULT, SSN NVARCHAR(250) COLLATE DATABASE_DEFAULT, Op DECIMAL(18,2), Dr DECIMAL(18,2), Cr DECIMAL(18,2));
    INSERT INTO #L
    SELECT b.AccCode, ISNULL(a.AccName, b.AccCode + N' (not in Chart of Accounts)'), COALESCE(a.GroupCode, LEFT(b.AccCode, 1)), COALESCE(a.GroupName, N'Group ' + LEFT(b.AccCode, 1)),
           COALESCE(a.ControlCode, LEFT(b.AccCode, 3)), COALESCE(a.ControlName, N'Control ' + LEFT(b.AccCode, 3)), COALESCE(a.SubCode, LEFT(b.AccCode, 6)), COALESCE(a.SubName, N'Sub-Control ' + LEFT(b.AccCode, 6)),
           COALESCE(a.SubSubCode, LEFT(b.AccCode, 11)), COALESCE(a.SubSubName, N'Subsidiary ' + LEFT(b.AccCode, 11)), b.OpNet, b.PerDr, b.PerCr
    FROM #B b LEFT JOIN dbo.vw_Acc_Account a ON a.AccCode = b.AccCode
    WHERE b.OpNet <> 0 OR b.PerDr <> b.PerCr;

    CREATE TABLE #Out ([Level] INT, Code NVARCHAR(50), Name NVARCHAR(400), Particulars NVARCHAR(460), ParentCode NVARCHAR(50), Section NVARCHAR(50), Amount DECIMAL(18,2), IsTotal BIT, IsHighlighted BIT,
                       K0 INT, K1 NVARCHAR(50), K2 NVARCHAR(50), K3 NVARCHAR(50));
    INSERT INTO #Out
    SELECT q.Lv, q.Code, q.Name, q.Code + N' - ' + q.Name, q.Parent, CASE q.Sec WHEN 1 THEN N'Assets' ELSE N'Equities & Liabilities' END, CASE q.Sec WHEN 1 THEN q.Bal ELSE -q.Bal END, 0, 0, q.Sec, q.K1, q.K2, q.K3
    FROM (
        SELECT 2 AS Lv, C AS Code, MAX(CN) AS Name, CAST(NULL AS NVARCHAR(50)) AS Parent, SUM(Op + Dr - Cr) AS Bal, CASE WHEN LEFT(G, 1) = N'1' THEN 1 ELSE 3 END AS Sec, C AS K1, N'' AS K2, N'' AS K3 FROM #L WHERE LEFT(G, 1) IN (N'1', N'2') GROUP BY G, C
        UNION ALL
        SELECT 3, S, MAX(SN), C, SUM(Op + Dr - Cr), CASE WHEN LEFT(G, 1) = N'1' THEN 1 ELSE 3 END, C, S, N'' FROM #L WHERE LEFT(G, 1) IN (N'1', N'2') GROUP BY G, C, S
        UNION ALL
        SELECT 5, Code, Name, S, Op + Dr - Cr, CASE WHEN LEFT(G, 1) = N'1' THEN 1 ELSE 3 END, C, S, Code FROM #L WHERE LEFT(G, 1) IN (N'1', N'2') AND Op + Dr - Cr <> 0
    ) q;

    DECLARE @Assets DECIMAL(18,2), @Liab DECIMAL(18,2), @Before DECIMAL(18,2), @Current DECIMAL(18,2);
    SELECT @Assets  = ISNULL(SUM(CASE WHEN LEFT(G, 1) = N'1' THEN Op + Dr - Cr END), 0),
           @Liab    = ISNULL(-SUM(CASE WHEN LEFT(G, 1) = N'2' THEN Op + Dr - Cr END), 0),
           @Before  = ISNULL(-SUM(CASE WHEN LEFT(G, 1) IN (N'3', N'4') THEN Op END), 0),
           @Current = ISNULL(-SUM(CASE WHEN LEFT(G, 1) IN (N'3', N'4') THEN Dr - Cr END), 0)
    FROM #L;

    INSERT INTO #Out VALUES
        (1, N'', N'Total Assets', N'Total Assets', NULL, N'Assets', @Assets, 1, 0, 2, N'', N'', N''),
        (3, N'', N'Current period surplus / (deficit)', N'Current period surplus / (deficit)', N'201', N'Surplus', @Current, 0, 1, 4, N'1', N'', N'');
    IF @Before <> 0
        INSERT INTO #Out VALUES (3, N'', N'Retained surplus brought forward', N'Retained surplus brought forward', N'201', N'Surplus', @Before, 0, 1, 4, N'2', N'', N'');
    INSERT INTO #Out VALUES
        (1, N'', N'Total Equities & Liabilities', N'Total Equities & Liabilities', NULL, N'Equities & Liabilities', @Liab + @Before + @Current, 1, 0, 5, N'', N'', N'');

    SELECT [Level], Code, LEFT(Name, 250) AS ParticularName, LEFT(Particulars, 320) AS Particulars, ParentCode, Section, CAST(0 AS DECIMAL(18,2)) AS Debit, CAST(0 AS DECIMAL(18,2)) AS Credit, Amount, IsTotal, IsHighlighted, @BranchCode AS BranchCode
    FROM #Out ORDER BY K0, K1, K2, K3, [Level];
END
GO

PRINT 'SP_Rpt_CashFlowStatement';
GO
/* =====================================================================================
   SP_Rpt_CashFlowStatement
   Cash Flow Statement. Opening and closing cash equal the Trial Balance of the cash and bank accounts (102004).
   Investing = 101, Financing = 201 and 202, Operating = everything else.
   Result set 1: activity lines   2: summary and reconciliation
   Reads posted vouchers through fn_Acc_Balance, the same source as every other accounts report.
   Result columns are unchanged, so the screens, PDF and Excel keep working.
   Safe to run multiple times.
   ===================================================================================== */
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE [dbo].[SP_Rpt_CashFlowStatement]
    @Main_CompanyCode NVARCHAR(50) = NULL,
    @BranchCode       NVARCHAR(50) = NULL,
    @FromDate         DATETIME     = NULL,
    @ToDate           DATETIME     = NULL
AS
BEGIN
    SET NOCOUNT ON;

    IF @ToDate IS NULL SET @ToDate = CAST(GETDATE() AS DATE);
    IF @FromDate IS NULL SET @FromDate = DATEADD(MONTH, -3, CAST(@ToDate AS DATE));
    SET @BranchCode = LTRIM(RTRIM(ISNULL(@BranchCode, N'')));
    IF @BranchCode IN (N'All', N'0') SET @BranchCode = N'';

    CREATE TABLE #B (AccCode NVARCHAR(50) COLLATE DATABASE_DEFAULT PRIMARY KEY, OpNet DECIMAL(18,2), PerDr DECIMAL(18,2), PerCr DECIMAL(18,2));
    INSERT INTO #B SELECT AccCode, OpNet, PerDr, PerCr FROM dbo.fn_Acc_Balance(@Main_CompanyCode, @BranchCode, @FromDate, @ToDate) OPTION (RECOMPILE);

    DECLARE @Open DECIMAL(18,2), @Move DECIMAL(18,2);
    SELECT @Open = ISNULL(SUM(OpNet), 0), @Move = ISNULL(SUM(PerDr - PerCr), 0) FROM #B WHERE AccCode LIKE N'102004%';

    /* the other side of every voucher that touches cash or bank */
    CREATE TABLE #A (Ord INT, AccCode NVARCHAR(50) COLLATE DATABASE_DEFAULT, Net DECIMAL(18,2));
    INSERT INTO #A
    SELECT CASE WHEN d.AccCode LIKE N'101%' THEN 2 WHEN d.AccCode LIKE N'201%' OR d.AccCode LIKE N'202%' THEN 3 ELSE 1 END, d.AccCode, SUM(ISNULL(d.CreditAmount, 0) - ISNULL(d.DebitAmount, 0))
    FROM dbo.fn_Acc_PostedVoucher(@Main_CompanyCode, @BranchCode) v
    INNER JOIN dbo.Acc_VoucherEntryDetails d ON d.VoucherEntryCodeNo = v.VoucherEntryCodeNo
    WHERE v.VoucherDate >= CAST(@FromDate AS DATE) AND v.VoucherDate < DATEADD(DAY, 1, CAST(@ToDate AS DATE))
      AND (d.IsActive IS NULL OR d.IsActive NOT IN (N'0', N'N'))
      AND d.AccCode NOT LIKE N'102004%'
      AND EXISTS (SELECT 1 FROM dbo.Acc_VoucherEntryDetails x WHERE x.VoucherEntryCodeNo = v.VoucherEntryCodeNo AND x.AccCode LIKE N'102004%')
    GROUP BY d.AccCode
    HAVING SUM(ISNULL(d.CreditAmount, 0) - ISNULL(d.DebitAmount, 0)) <> 0
    OPTION (RECOMPILE);

    SELECT CHOOSE(a.Ord, N'Operating', N'Investing', N'Financing') AS ActivityType, a.Ord AS ActivityOrder, a.AccCode AS GeneralLedgerCodeNo, n.AccName AS GeneralLedgerName,
           ISNULL(g.SubName, N'General Activity') AS SubSubsidiaryLedgerName, CASE WHEN a.Net > 0 THEN a.Net ELSE 0 END AS TotalReceipts, CASE WHEN a.Net < 0 THEN -a.Net ELSE 0 END AS TotalPayments, a.Net AS NetAmount,
           CASE WHEN a.Net >= 0 THEN N'Receipts from ' ELSE N'Payments for ' END + n.AccName AS DisplayLabel
    FROM #A a
    LEFT JOIN dbo.vw_Acc_Account g ON g.AccCode = a.AccCode
    CROSS APPLY (SELECT ISNULL(g.AccName, a.AccCode) AS AccName) n
    ORDER BY a.Ord, a.Net DESC, n.AccName;

    DECLARE @Op DECIMAL(18,2), @Inv DECIMAL(18,2), @Fin DECIMAL(18,2);
    SELECT @Op = ISNULL(SUM(CASE Ord WHEN 1 THEN Net END), 0), @Inv = ISNULL(SUM(CASE Ord WHEN 2 THEN Net END), 0), @Fin = ISNULL(SUM(CASE Ord WHEN 3 THEN Net END), 0) FROM #A;

    SELECT @Open AS OpeningCashAndBank, @Op AS OperatingCashFlow, @Inv AS InvestingCashFlow, @Fin AS FinancingCashFlow, @Op + @Inv + @Fin AS NetCashFlow, @Open + @Move AS ClosingCashAndBank,
           @Move - (@Op + @Inv + @Fin) AS Difference, CASE WHEN @Move = @Op + @Inv + @Fin THEN 1 ELSE 0 END AS IsReconciled;
END
GO

PRINT 'Rpt_proc_GeneralLedgerReport';
GO
/* =====================================================================================
   Rpt_proc_GeneralLedgerReport
   General Ledger: opening balance, every posted line with its counter head, and the running balance.
   Several accounts: rows are grouped by account, each with its own opening and running balance.
   Result set 1: header and totals   2: ledger rows
   Reads posted vouchers through fn_Acc_Balance, the same source as every other accounts report.
   Result columns are unchanged, so the screens, PDF and Excel keep working.
   Safe to run multiple times.
   ===================================================================================== */
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE [dbo].[Rpt_proc_GeneralLedgerReport]
    @CompanyCode          NVARCHAR(50)  = NULL,
    @BranchCode           NVARCHAR(50)  = NULL,
    @GeneralLedgerCodeNos NVARCHAR(MAX) = NULL,
    @FromDate             DATE          = NULL,
    @ToDate               DATE          = NULL,
    @AccountLevel         INT           = 5
AS
BEGIN
    SET NOCOUNT ON;

    IF @ToDate IS NULL OR YEAR(@ToDate) <= 1900 SET @ToDate = CAST(GETDATE() AS DATE);
    IF @FromDate IS NULL OR YEAR(@FromDate) <= 1900 SET @FromDate = DATEADD(MONTH, -3, @ToDate);
    IF @AccountLevel IS NULL OR @AccountLevel NOT BETWEEN 1 AND 5 SET @AccountLevel = 5;

    /* ---------- accounts asked for, at any level ---------- */
    CREATE TABLE #Req (Code NVARCHAR(200) COLLATE DATABASE_DEFAULT PRIMARY KEY);
    INSERT INTO #Req
    SELECT DISTINCT LEFT(LTRIM(RTRIM(value)), 200) FROM STRING_SPLIT(REPLACE(ISNULL(@GeneralLedgerCodeNos, N''), N';', N','), N',')
    WHERE LTRIM(RTRIM(value)) <> N'' AND UPPER(LTRIM(RTRIM(value))) <> N'ALL';
    DECLARE @All BIT = CASE WHEN EXISTS (SELECT 1 FROM #Req) THEN 0 ELSE 1 END;

    CREATE TABLE #Sel (AccCode NVARCHAR(50) COLLATE DATABASE_DEFAULT PRIMARY KEY);
    IF @All = 0
        INSERT INTO #Sel
        SELECT DISTINCT g.GeneralLedgerCodeNo FROM dbo.Acc_GeneralLedger g INNER JOIN #Req r
            ON r.Code = CASE @AccountLevel WHEN 1 THEN g.GroupLedgerCodeNo WHEN 2 THEN g.ControlLedgerCodeNo WHEN 3 THEN g.SubControlLedgerCodeNo WHEN 4 THEN g.SubsidiaryLedgerCodeNo ELSE g.GeneralLedgerCodeNo END
            OR (@AccountLevel = 5 AND r.Code = g.GeneralLedgerName);

    /* ---------- opening balance of each account ---------- */
    CREATE TABLE #B (AccCode NVARCHAR(50) COLLATE DATABASE_DEFAULT PRIMARY KEY, OpNet DECIMAL(18,2), PerDr DECIMAL(18,2), PerCr DECIMAL(18,2));
    INSERT INTO #B SELECT b.AccCode, b.OpNet, b.PerDr, b.PerCr FROM dbo.fn_Acc_Balance(@CompanyCode, @BranchCode, @FromDate, @ToDate) b
    WHERE @All = 1 OR EXISTS (SELECT 1 FROM #Sel s WHERE s.AccCode = b.AccCode) OPTION (RECOMPILE);

    DECLARE @Count INT = CASE WHEN @All = 1 THEN (SELECT COUNT(*) FROM #B) ELSE (SELECT COUNT(*) FROM #Sel) END, @Multi BIT;
    SET @Multi = CASE WHEN @All = 0 AND @Count <= 1 THEN 0 ELSE 1 END;

    /* ---------- header ---------- */
    DECLARE @CompanyName NVARCHAR(300), @BranchName NVARCHAR(300) = N'All Branches', @Code NVARCHAR(MAX) = N'ALL', @Name NVARCHAR(500) = N'All Account Heads', @Path NVARCHAR(MAX) = N'All Accounts';
    SELECT TOP (1) @CompanyName = CompanyName FROM dbo.Core_Company ORDER BY CASE WHEN CompanyCode = @CompanyCode THEN 0 ELSE 1 END, CompanyCode;
    IF NULLIF(@BranchCode, N'') IS NOT NULL AND @BranchCode NOT IN (N'All', N'0')
        SET @BranchName = ISNULL((SELECT TOP (1) BranchName FROM dbo.Core_Branch WHERE BranchCode = @BranchCode), @BranchCode);
    IF @All = 0 AND @Count = 1
        SELECT @Code = a.AccCode, @Name = a.AccName,
               @Path = CONCAT_WS(N' › ', a.GroupCode + N'-' + a.GroupName, a.ControlCode + N'-' + a.ControlName, a.SubCode + N'-' + a.SubName, a.SubSubCode + N'-' + a.SubSubName)
        FROM dbo.vw_Acc_Account a INNER JOIN #Sel s ON s.AccCode = a.AccCode;
    ELSE IF @All = 0
        SELECT @Code = ISNULL(STRING_AGG(CAST(s.AccCode AS NVARCHAR(MAX)), N', '), N''), @Path = ISNULL(STRING_AGG(CAST(s.AccCode + N' – ' + a.AccName AS NVARCHAR(MAX)), N'; '), N''), @Name = CONVERT(NVARCHAR(10), @Count) + N' Accounts Selected'
        FROM #Sel s INNER JOIN dbo.vw_Acc_Account a ON a.AccCode = s.AccCode;

    SELECT ISNULL(NULLIF(@CompanyName, N''), N'Formosa Logistics Limited') AS CompanyName, @BranchName AS BranchName, @Code AS AccountCode, @Name AS AccountName, @Path AS HierarchyPath, @FromDate AS FromDate, @ToDate AS ToDate,
           ISNULL(SUM(OpNet), 0) AS OpeningBalance, ISNULL(SUM(PerDr), 0) AS TotalDebit, ISNULL(SUM(PerCr), 0) AS TotalCredit, ISNULL(SUM(OpNet + PerDr - PerCr), 0) AS ClosingBalance
    FROM #B;

    /* ---------- rows ---------- */
    CREATE TABLE #T (AccCode NVARCHAR(50) COLLATE DATABASE_DEFAULT, Ord TINYINT, VoucherDate DATETIME, DetailId NUMERIC(18,0), VoucherEntryCodeNo NVARCHAR(50) COLLATE DATABASE_DEFAULT, VoucherNo NVARCHAR(50) COLLATE DATABASE_DEFAULT,
                     TypeCode NVARCHAR(50) COLLATE DATABASE_DEFAULT, InvoiceNo NVARCHAR(50) COLLATE DATABASE_DEFAULT, Narration NVARCHAR(MAX) COLLATE DATABASE_DEFAULT, Debit DECIMAL(18,2), Credit DECIMAL(18,2), Net DECIMAL(18,2));
    INSERT INTO #T
    SELECT LTRIM(RTRIM(d.AccCode)), 1, v.VoucherDate, d.autoId, v.VoucherEntryCodeNo, v.VoucherNo, v.VoucherType_Code, v.InvoiceNo, COALESCE(NULLIF(LTRIM(RTRIM(v.Narration)), N''), d.Description, N''),
           ISNULL(d.DebitAmount, 0), ISNULL(d.CreditAmount, 0), ISNULL(d.DebitAmount, 0) - ISNULL(d.CreditAmount, 0)
    FROM dbo.fn_Acc_PostedVoucher(@CompanyCode, @BranchCode) v
    INNER JOIN dbo.Acc_VoucherEntryDetails d ON d.VoucherEntryCodeNo = v.VoucherEntryCodeNo
    WHERE v.VoucherDate >= @FromDate AND v.VoucherDate < DATEADD(DAY, 1, @ToDate)
      AND (d.IsActive IS NULL OR d.IsActive NOT IN (N'0', N'N')) AND d.AccCode <> N''
      AND (@All = 1 OR EXISTS (SELECT 1 FROM #Sel s WHERE s.AccCode = d.AccCode))
    OPTION (RECOMPILE);

    /* opening of each account: a visible row when several accounts are listed */
    INSERT INTO #T
    SELECT b.AccCode, 0, @FromDate, 0, NULL, N'', N'', N'', N'Opening balance', 0, 0, b.OpNet FROM #B b
    WHERE b.OpNet <> 0 OR EXISTS (SELECT 1 FROM #T t WHERE t.AccCode = b.AccCode);

    SELECT q.VoucherDate AS [Date], q.VoucherNo, q.TypeCode AS VoucherType, q.InvoiceNo,
           CASE WHEN @Multi = 1 THEN N'[' + ISNULL(a.AccName, q.AccCode) + N'] ' ELSE N'' END + q.Narration AS Narration, ISNULL(o.CounterHead, N'') AS CounterHead, q.Debit, q.Credit, q.RunningBalance
    FROM (SELECT t.*, SUM(t.Net) OVER (PARTITION BY t.AccCode ORDER BY t.Ord, t.VoucherDate, t.DetailId ROWS UNBOUNDED PRECEDING) AS RunningBalance FROM #T t) q
    LEFT JOIN dbo.vw_Acc_Account a ON a.AccCode = q.AccCode
    OUTER APPLY (
        /* one opposite account: its name. More than one: as per details */
        SELECT CASE WHEN COUNT(*) > 1 THEN N'(as per details)' ELSE MAX(COALESCE(c.AccName + CASE WHEN c.SubSubName <> c.AccName THEN N' (' + c.SubSubName + N')' ELSE N'' END, NULLIF(x.Description, N''), x.AccCode)) END AS CounterHead
        FROM dbo.Acc_VoucherEntryDetails x LEFT JOIN dbo.vw_Acc_Account c ON c.AccCode = x.AccCode
        WHERE x.VoucherEntryCodeNo = q.VoucherEntryCodeNo AND ((q.Debit > 0 AND x.CreditAmount > 0) OR (q.Credit > 0 AND x.DebitAmount > 0))
    ) o
    WHERE q.Ord = 1 OR @Multi = 1
    ORDER BY q.AccCode, q.Ord, q.VoucherDate, q.DetailId;
END
GO

PRINT 'Rpt_proc_JobBillEntryReport';
GO
/* =====================================================================================
   Rpt_proc_JobBillEntryReport
   One procedure for the whole Job Bill Entry Report. Every mode uses the same filters and the
   same charge classes, so grid, cards and PDF always agree.
     @Mode = 'OPTIONS'  branches, shipment modes, customers and bill numbers for the filters
             'SUMMARY'  the cards above the grid
             'GRID'     one page: 1. counts  2. rows
             'PRINT'    bill PDF: 1. bills  2. charges
   Due = net bill - payments received. (Before, a bill was 'paid' as soon as it had a voucher.)
   Replaces SP_JobBillEntryReport_PrintData.
   Safe to run multiple times.
   ===================================================================================== */
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE [dbo].[Rpt_proc_JobBillEntryReport]
    @Mode            NVARCHAR(10),
    @FromDate        DATE          = NULL,
    @ToDate          DATE          = NULL,
    @BranchCode      NVARCHAR(20)  = NULL,
    @ShipmentModes   NVARCHAR(MAX) = NULL,      -- comma separated
    @CustomerIds     NVARCHAR(MAX) = NULL,
    @BillNos         NVARCHAR(MAX) = NULL,
    @SelectedBillNos NVARCHAR(MAX) = NULL,      -- PRINT: only the ticked bills
    @SearchTerm      NVARCHAR(200) = NULL,
    @PageNumber      INT           = 1,
    @PageSize        INT           = 10,        -- -1 = all
    @SortColumn      NVARCHAR(50)  = NULL,
    @SortOrder       NVARCHAR(4)   = N'desc'
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @Where NVARCHAR(MAX) = N' WHERE 1 = 1', @Search NVARCHAR(400) = N'', @From NVARCHAR(100) = N' FROM dbo.CF_BillEntry b', @Sql NVARCHAR(MAX), @Order NVARCHAR(300), @Like NVARCHAR(420),
            @Dir NVARCHAR(5) = CASE WHEN LOWER(@SortOrder) = N'asc' THEN N' ASC' ELSE N' DESC' END, @Total INT = 0, @Filtered INT = 0, @Offset INT = 0, @Dummy INT;

    SET @BranchCode      = CASE WHEN UPPER(LTRIM(RTRIM(@BranchCode))) IN (N'', N'ALL') THEN NULL ELSE LTRIM(RTRIM(@BranchCode)) END;
    SET @ShipmentModes   = NULLIF(LTRIM(RTRIM(@ShipmentModes)), N'');
    SET @CustomerIds     = NULLIF(LTRIM(RTRIM(@CustomerIds)), N'');
    SET @BillNos         = NULLIF(LTRIM(RTRIM(@BillNos)), N'');
    SET @SelectedBillNos = NULLIF(LTRIM(RTRIM(@SelectedBillNos)), N'');
    SET @SearchTerm      = NULLIF(LTRIM(RTRIM(@SearchTerm)), N'');

    /* ---------- filters: only the ones in use are added ---------- */
    IF @SelectedBillNos IS NOT NULL AND @Mode = N'PRINT'
        SET @Where += N' AND b.BillNo IN (SELECT LTRIM(RTRIM(value)) FROM STRING_SPLIT(@SelectedBillNos, N'',''))';
    ELSE
    BEGIN
        IF @FromDate IS NOT NULL SET @Where += N' AND b.BillDate >= @FromDate';
        IF @ToDate   IS NOT NULL SET @Where += N' AND b.BillDate < DATEADD(DAY, 1, @ToDate)';
        IF @BranchCode IS NOT NULL
            SET @Where += N' AND (b.CompanyCode = @BranchCode'
                        + CASE @BranchCode WHEN N'02' THEN N' OR b.JobNo LIKE N''%Ctg%''' WHEN N'03' THEN N' OR b.JobNo LIKE N''%Dha%'' OR b.ExpenseTypeID IN (N''0001'', N''0002'', N''0003'')' WHEN N'04' THEN N' OR b.JobNo LIKE N''%Pangaon%''' ELSE N'' END + N')';
        IF @Mode <> N'OPTIONS'
        BEGIN
            IF @ShipmentModes IS NOT NULL SET @Where += N' AND b.ExpenseTypeID IN (SELECT LTRIM(RTRIM(value)) FROM STRING_SPLIT(@ShipmentModes, N'',''))';
            IF @CustomerIds   IS NOT NULL SET @Where += N' AND b.CustomerID IN (SELECT LTRIM(RTRIM(value)) FROM STRING_SPLIT(@CustomerIds, N'',''))';
            IF @BillNos       IS NOT NULL SET @Where += N' AND b.BillNo IN (SELECT LTRIM(RTRIM(value)) FROM STRING_SPLIT(@BillNos, N'',''))';
            IF @SearchTerm    IS NOT NULL
            BEGIN
                SET @Like = N'%' + REPLACE(REPLACE(REPLACE(@SearchTerm, N'[', N'[[]'), N'%', N'[%]'), N'_', N'[_]') + N'%';
                SET @Search = N' AND (b.BillNo LIKE @Like OR b.JobNo LIKE @Like OR b.MaterialDescription LIKE @Like)';
            END
        END
    END

    DECLARE @Params NVARCHAR(MAX) = N'@FromDate DATE, @ToDate DATE, @BranchCode NVARCHAR(20), @ShipmentModes NVARCHAR(MAX), @CustomerIds NVARCHAR(MAX), @BillNos NVARCHAR(MAX), @SelectedBillNos NVARCHAR(MAX), @Like NVARCHAR(420), @Offset INT, @Fetch INT, @Cnt INT OUTPUT';

    /* ================================= OPTIONS ================================= */
    IF @Mode = N'OPTIONS'
    BEGIN
        CREATE TABLE #O (BillNo NVARCHAR(50) COLLATE DATABASE_DEFAULT, ExpenseTypeID NVARCHAR(50) COLLATE DATABASE_DEFAULT, CustomerID NVARCHAR(50) COLLATE DATABASE_DEFAULT);
        SET @Sql = N'INSERT INTO #O SELECT b.BillNo, b.ExpenseTypeID, b.CustomerID' + @From + @Where + N' OPTION (RECOMPILE);';
        EXEC sp_executesql @Sql, @Params, @FromDate, @ToDate, @BranchCode, @ShipmentModes, @CustomerIds, @BillNos, @SelectedBillNos, @Like, 0, 0, @Dummy OUTPUT;

        SELECT BranchCode AS Code, BranchName AS Name FROM dbo.Core_Branch WHERE BranchCode <> N'' AND BranchName <> N'' ORDER BY BranchName;

        SELECT o.Code, COALESCE(NULLIF(t.ExpenseType, N''), o.Code) AS Name
        FROM (SELECT DISTINCT ExpenseTypeID AS Code FROM #O WHERE ExpenseTypeID <> N'') o
        OUTER APPLY (SELECT TOP (1) x.ExpenseType FROM dbo.CF_Def_ExpenseType x WHERE x.ExpenseTypeID = o.Code) t ORDER BY Name;

        /* each list follows the choices made before it */
        IF @ShipmentModes IS NOT NULL DELETE FROM #O WHERE ISNULL(ExpenseTypeID, N'') NOT IN (SELECT LTRIM(RTRIM(value)) FROM STRING_SPLIT(@ShipmentModes, N','));
        SELECT o.Code, COALESCE(NULLIF(c.CustomerName, N''), o.Code) AS Name
        FROM (SELECT DISTINCT CustomerID AS Code FROM #O WHERE CustomerID <> N'') o
        OUTER APPLY (SELECT TOP (1) x.CustomerName FROM dbo.Sales_Customer x WHERE x.CustomerID = o.Code) c ORDER BY Name;

        IF @CustomerIds IS NOT NULL DELETE FROM #O WHERE ISNULL(CustomerID, N'') NOT IN (SELECT LTRIM(RTRIM(value)) FROM STRING_SPLIT(@CustomerIds, N','));
        SELECT DISTINCT BillNo FROM #O WHERE BillNo <> N'' ORDER BY BillNo;
        RETURN;
    END

    /* ================================= SUMMARY ================================= */
    IF @Mode = N'SUMMARY'
    BEGIN
        SET @Sql = N'
        SELECT b.TC, b.BillNo, b.BillDate, ISNULL(b.BillAmount, 0) - ISNULL(b.SpecialDiscount, 0) AS Net INTO #S' + @From + @Where + @Search + N' OPTION (RECOMPILE);
        SELECT COUNT(*) AS TotalBillCount, ISNULL(SUM(s.Net), 0) AS NetServiceValue,
               ISNULL(SUM(s.Net - ISNULL(r.Received, 0)), 0) AS TotalDueOutstanding,
               ISNULL(MAX(l.Net), 0) AS LastServiceValue, ISNULL(FORMAT(MAX(l.BillDate), ''dd MMM yyyy'', ''en-US''), ''-'') AS LastServiceDate, ISNULL(NULLIF(MAX(l.BillNo), N''''), N''-'') AS LastBillNo
        FROM #S s
        LEFT JOIN (SELECT p.InvoiceNo, SUM(p.Amount) AS Received FROM dbo.PaymentReceiveDetails p GROUP BY p.InvoiceNo) r ON r.InvoiceNo = s.BillNo
        LEFT JOIN (SELECT TOP (1) TC, Net, BillDate, BillNo FROM #S ORDER BY BillDate DESC, TC DESC) l ON l.TC = s.TC;';
        EXEC sp_executesql @Sql, @Params, @FromDate, @ToDate, @BranchCode, @ShipmentModes, @CustomerIds, @BillNos, @SelectedBillNos, @Like, 0, 0, @Dummy OUTPUT;
        RETURN;
    END

    /* ============================= GRID and PRINT ============================= */
    SET @Sql = N'SELECT @Cnt = COUNT(*)' + @From + @Where + N' OPTION (RECOMPILE);';
    EXEC sp_executesql @Sql, @Params, @FromDate, @ToDate, @BranchCode, @ShipmentModes, @CustomerIds, @BillNos, @SelectedBillNos, @Like, 0, 0, @Total OUTPUT;
    SET @Filtered = @Total;
    IF @Search <> N'' AND @Total > 0
    BEGIN
        SET @Sql = N'SELECT @Cnt = COUNT(*)' + @From + @Where + @Search + N' OPTION (RECOMPILE);';
        EXEC sp_executesql @Sql, @Params, @FromDate, @ToDate, @BranchCode, @ShipmentModes, @CustomerIds, @BillNos, @SelectedBillNos, @Like, 0, 0, @Filtered OUTPUT;
    END

    CREATE TABLE #Page (Seq INT IDENTITY(1,1) PRIMARY KEY, TC NUMERIC(18,0) NOT NULL);
    SET @Order = CASE LOWER(ISNULL(@SortColumn, N''))
            WHEN N'totalamount' THEN N'b.BillAmount' WHEN N'billamount' THEN N'b.BillAmount' WHEN N'deduction' THEN N'b.SpecialDiscount' WHEN N'specialdiscount' THEN N'b.SpecialDiscount' WHEN N'docweight' THEN N'b.DocWeight' WHEN N'netamount' THEN N'ISNULL(b.BillAmount, 0) - ISNULL(b.SpecialDiscount, 0)'
            WHEN N'weight' THEN N'b.DocWeight' WHEN N'quantity' THEN N'b.Quantity' WHEN N'billno' THEN N'b.BillNo' WHEN N'jobno' THEN N'b.JobNo' WHEN N'materialdescription' THEN N'LEFT(b.MaterialDescription, 200)'
            WHEN N'billdate' THEN N'b.BillDate' ELSE N'' END;
    SET @Order = CASE WHEN @Order = N'' OR @Mode = N'PRINT' THEN N'b.BillDate DESC, b.TC DESC' ELSE @Order + @Dir + N', b.TC DESC' END;

    IF @Filtered > 0
    BEGIN
        IF ISNULL(@PageNumber, 0) < 1 SET @PageNumber = 1;
        IF @PageSize IS NULL OR @PageSize = 0 SET @PageSize = 10;
        IF @PageSize < 0 OR @Mode = N'PRINT' BEGIN SET @PageNumber = 1; SET @PageSize = @Filtered; END
        ELSE IF CAST(@PageNumber - 1 AS BIGINT) * @PageSize >= @Filtered SET @PageNumber = (@Filtered - 1) / @PageSize + 1;
        SET @Offset = (@PageNumber - 1) * @PageSize;
        SET @Sql = N'INSERT INTO #Page (TC) SELECT b.TC' + @From + @Where + @Search + N' ORDER BY ' + @Order + N' OFFSET @Offset ROWS FETCH NEXT @Fetch ROWS ONLY OPTION (RECOMPILE);';
        EXEC sp_executesql @Sql, @Params, @FromDate, @ToDate, @BranchCode, @ShipmentModes, @CustomerIds, @BillNos, @SelectedBillNos, @Like, @Offset, @PageSize, @Dummy OUTPUT;
    END

    /* charges of these bills, classified once for grid and PDF
       4 receiptable, 6 non-receiptable, 7 transport, 8 agency heads, 9 minimum commission, 2 commission on invoice value */
    CREATE TABLE #Charge (BillNo NVARCHAR(50) COLLATE DATABASE_DEFAULT, ExpenseHead NVARCHAR(600) COLLATE DATABASE_DEFAULT, BillAmount DECIMAL(18,2), IsReceiptable INT, Id NUMERIC(18,0));
    CREATE CLUSTERED INDEX IX_Charge ON #Charge (BillNo);

    INSERT INTO #Charge
    SELECT c.BillNo, LTRIM(RTRIM(CONCAT(COALESCE(NULLIF(c.BillHead, N''), h.CHCHead), N' ', c.CHCHeadDescription))), c.BillAmount,
           CASE WHEN c.CHCID IN (N'00007', N'00021') THEN 8 WHEN LEFT(COALESCE(NULLIF(c.IsReceiptable, N''), h.IsReceiptable), 1) = N'Y' THEN 4 ELSE 6 END, c.TC
    FROM #Page k INNER JOIN dbo.CF_BillEntry b ON b.TC = k.TC
    INNER JOIN dbo.CF_BillEntryDetails_CHCHead c ON c.BillNo = b.BillNo
    OUTER APPLY (SELECT TOP (1) x.CHCHead, x.IsReceiptable FROM dbo.CustomerHandilingCharge x WHERE x.CHCID = c.CHCID) h
    WHERE c.BillAmount > 0;

    INSERT INTO #Charge
    SELECT c.BillNo, COALESCE(NULLIF(h.ExpenseHead, N''), c.BillHead), a.Amount, CASE WHEN h.ServiceTypeID = N'0003' THEN 7 WHEN h.IsReceiptable LIKE N'Y%' THEN 4 ELSE 6 END, c.TC
    FROM #Page k INNER JOIN dbo.CF_BillEntry b ON b.TC = k.TC
    INNER JOIN dbo.CF_BillEntryDetails c ON c.BillNo = b.BillNo
    CROSS APPLY (SELECT CASE WHEN c.ExpenseBillAmount > 0 THEN c.ExpenseBillAmount ELSE c.ActualAmount END AS Amount) a
    OUTER APPLY (SELECT TOP (1) x.ExpenseHead, x.ServiceTypeID, x.IsReceiptable FROM dbo.CF_Def_ExpenseHead x WHERE x.ExpenseHeadID = c.ExpenseHeadID) h
    WHERE a.Amount > 0;

    /* agency commission: the higher of the minimum and the percentage on invoice value */
    INSERT INTO #Charge
    SELECT b.BillNo, CASE WHEN i.OnInv > ISNULL(b.MinimumAgencyCommission, 0) THEN CONCAT(N'On Invoice Value (', CAST(ROUND(ISNULL(b.LCValue, 0) * ISNULL(b.FOBValueBDT, 1), 2) AS DECIMAL(18,2)), N' X ', b.OnInvoiceValue, N'%)')
                          WHEN b.OnInvoiceValue > 0 THEN CONCAT(N'Agency Commission (', b.OnInvoiceValue, N'%)') ELSE N'Agency Commission' END,
           CASE WHEN i.OnInv > ISNULL(b.MinimumAgencyCommission, 0) THEN i.OnInv ELSE b.MinimumAgencyCommission END, CASE WHEN i.OnInv > ISNULL(b.MinimumAgencyCommission, 0) THEN 2 ELSE 9 END, 0
    FROM #Page k INNER JOIN dbo.CF_BillEntry b ON b.TC = k.TC
    OUTER APPLY (SELECT TOP (1) x.LCValue FROM dbo.Sep_Documentation x WHERE x.JobNo = b.JobNo) d
    CROSS APPLY (SELECT CAST((ISNULL(b.OnInvoiceValue, 0) * ISNULL(NULLIF(b.LCValue, 0), ISNULL(d.LCValue, 0)) * ISNULL(b.FOBValueBDT, 1) / 100.0) AS DECIMAL(18,2)) AS OnInv) i
    WHERE i.OnInv > 0 OR b.MinimumAgencyCommission > 0;

    IF @Mode = N'PRINT'
    BEGIN
        DECLARE @DefaultCompany NVARCHAR(100) = (SELECT TOP 1 CompanyName FROM dbo.Core_Company WHERE CompanyCode = '001');

        SELECT 
            ISNULL(@DefaultCompany, 'Formosa Logistics Limited') AS CompanyName,
            '21, Hazaribagh, Dhaka-1209' AS CompanyAddress,
            bi.BillNo,
            CASE WHEN bi.BillDate IS NULL OR CONVERT(VARCHAR(10), bi.BillDate, 103) = '01/01/1900' THEN '' 
                 ELSE CONVERT(VARCHAR(10), bi.BillDate, 103) END AS BillDate,
            ISNULL(bi.JobNo, '') AS JobNo,
            ISNULL(cus.CustomerName, ISNULL(cus.CustomerCompany, '')) AS CustomerName,
            ISNULL(NULLIF(bi.Address, ''), ISNULL(cus.CustomerAddress, '')) AS CustomerAddress,
            ISNULL(NULLIF(bi.MaterialDescription, ''), ISNULL(d.MaterialDescription, '')) AS MaterialDescription,

            -- Quantities & Units
            CASE WHEN bi.Quantity IS NOT NULL THEN CONCAT(FORMAT(bi.Quantity, '0.00'), ' ', ISNULL(ut3.UnitTypeName, ''))
                 WHEN d.Quntity1 IS NOT NULL THEN CONCAT(FORMAT(d.Quntity1, '0.00'), ' ', ISNULL(ut3.UnitTypeName, ''))
                 ELSE '' END AS Quantity,

            CASE WHEN d.PackingQuantity IS NOT NULL THEN CONCAT(FORMAT(d.PackingQuantity, '0.00'), ' ', ISNULL(ut5.UnitTypeName, ''))
                 ELSE '0.00' END AS PackingQuantity,

            CASE WHEN bi.DocWeight IS NOT NULL THEN CONCAT(FORMAT(bi.DocWeight, '0.00'), ' ', ISNULL(ut4.UnitTypeName, ''))
                 WHEN d.Quntity2 IS NOT NULL THEN CONCAT(FORMAT(d.Quntity2, '0.00'), ' ', ISNULL(ut4.UnitTypeName, ''))
                 ELSE '' END AS Weight,

            -- Document Info
            ISNULL(NULLIF(bi.BLNo, ''), ISNULL(d.BillNo, '')) AS BlNo,
            CASE WHEN bi.BLDate IS NOT NULL AND CONVERT(VARCHAR(10), bi.BLDate, 103) <> '01/01/1900' THEN CONVERT(VARCHAR(10), bi.BLDate, 103)
                 WHEN d.BLDate IS NOT NULL AND CONVERT(VARCHAR(10), d.BLDate, 103) <> '01/01/1900' THEN CONVERT(VARCHAR(10), d.BLDate, 103)
                 ELSE '' END AS BlDate,

            ISNULL(NULLIF(bi.BENo, ''), ISNULL(d.BENo, '')) AS BeNo,
            CASE WHEN bi.BEDate IS NOT NULL AND CONVERT(VARCHAR(10), bi.BEDate, 103) <> '01/01/1900' THEN CONVERT(VARCHAR(10), bi.BEDate, 103)
                 WHEN d.BEDate IS NOT NULL AND CONVERT(VARCHAR(10), d.BEDate, 103) <> '01/01/1900' THEN CONVERT(VARCHAR(10), d.BEDate, 103)
                 ELSE '' END AS BeDate,

            ISNULL(NULLIF(bi.InvNo, ''), ISNULL(d.InvoiceNo, '')) AS InvoiceNo,
            CASE WHEN bi.InvDate IS NOT NULL AND CONVERT(VARCHAR(10), bi.InvDate, 103) <> '01/01/1900' THEN CONVERT(VARCHAR(10), bi.InvDate, 103)
                 WHEN d.InvoiceDate IS NOT NULL AND CONVERT(VARCHAR(10), d.InvoiceDate, 103) <> '01/01/1900' THEN CONVERT(VARCHAR(10), d.InvoiceDate, 103)
                 ELSE '' END AS InvoiceDate,

            ISNULL(d.ExpNo, '') AS ExpNo,
            CASE WHEN d.ExpDate IS NOT NULL AND CONVERT(VARCHAR(10), d.ExpDate, 103) <> '01/01/1900' THEN CONVERT(VARCHAR(10), d.ExpDate, 103)
                 ELSE '' END AS ExpDate,

            ISNULL(d.HAWB, '') AS HawbNo,
            ISNULL(dest.PortName, ISNULL(bi.Destination, '')) AS Destination,

            CASE WHEN bi.DocRecvDate IS NOT NULL AND CONVERT(VARCHAR(10), bi.DocRecvDate, 103) <> '01/01/1900' THEN CONVERT(VARCHAR(10), bi.DocRecvDate, 103)
                 WHEN d.DocReceivedDate IS NOT NULL AND CONVERT(VARCHAR(10), d.DocReceivedDate, 103) <> '01/01/1900' THEN CONVERT(VARCHAR(10), d.DocReceivedDate, 103)
                 ELSE '' END AS DocRecvDate,

            CASE WHEN bi.ArrivalDate IS NOT NULL AND CONVERT(VARCHAR(10), bi.ArrivalDate, 103) <> '01/01/1900' THEN CONVERT(VARCHAR(10), bi.ArrivalDate, 103)
                 WHEN d.ATA IS NOT NULL AND CONVERT(VARCHAR(10), d.ATA, 103) <> '01/01/1900' THEN CONVERT(VARCHAR(10), d.ATA, 103)
                 ELSE '' END AS ArrivalDate,

            CASE WHEN bi.DeliveryDate IS NOT NULL AND CONVERT(VARCHAR(10), bi.DeliveryDate, 103) <> '01/01/1900' THEN CONVERT(VARCHAR(10), bi.DeliveryDate, 103)
                 WHEN d.DateOfClearence IS NOT NULL AND CONVERT(VARCHAR(10), d.DateOfClearence, 103) <> '01/01/1900' THEN CONVERT(VARCHAR(10), d.DateOfClearence, 103)
                 ELSE '' END AS DeliveryDate,

            ISNULL(NULLIF(d.LCNo, ''), ISNULL(d.LCANo, '')) AS LcNo,
            CASE WHEN d.LCDate IS NOT NULL AND CONVERT(VARCHAR(10), d.LCDate, 103) <> '01/01/1900' THEN CONVERT(VARCHAR(10), d.LCDate, 103)
                 ELSE '' END AS LcDate,

            ISNULL(curr.ShortName, ISNULL(curr.CurrencyName, ISNULL(bi.InvoiceCurrencyId, 'USD'))) AS Currency,
            ISNULL(bi.InvoiceValue, d.InvoiceValue) AS InvoiceValue,
            ISNULL(bi.AssessableValue, d.AssessableValue) AS AssessableValue,

            bi.BillAmount,
            bi.SpecialDiscount,
            bi.Remarks
        FROM #Page k
        INNER JOIN dbo.CF_BillEntry bi ON bi.TC = k.TC
        OUTER APPLY (SELECT TOP (1) * FROM dbo.Sep_Documentation x WHERE x.JobNo = bi.JobNo) d
        OUTER APPLY (SELECT TOP (1) * FROM dbo.Sales_Customer x WHERE x.CustomerID = COALESCE(NULLIF(bi.CustomerID, ''), d.CustomerID)) cus
        LEFT JOIN dbo.Sales_Def_PortName dest ON bi.Destination = dest.PortNameId
        LEFT JOIN dbo.CA_Def_Currency curr ON COALESCE(NULLIF(bi.InvoiceCurrencyId, ''), d.InvoiceCurrencyId) = curr.CurrencyId
        LEFT JOIN dbo.RMG_Prod_Def_UnitType ut3 ON COALESCE(NULLIF(bi.QunitTypeId, ''), d.Unit1) = ut3.UnitTypID
        LEFT JOIN dbo.RMG_Prod_Def_UnitType ut4 ON COALESCE(NULLIF(bi.WunitTypeId, ''), d.Unit2) = ut4.UnitTypID
        LEFT JOIN dbo.RMG_Prod_Def_UnitType ut5 ON d.PackingUnitType = ut5.UnitTypID
        ORDER BY k.Seq;

        SELECT BillNo, ExpenseHead, BillAmount, IsReceiptable FROM #Charge ORDER BY BillNo, IsReceiptable, Id;
        RETURN;
    END

    SELECT @Total AS TotalCount, @Filtered AS FilteredCount;

    SELECT @Offset + k.Seq AS Sl, b.BillNo, ISNULL(CONVERT(NVARCHAR(10), b.BillDate, 103), N'-') AS BillDate, ISNULL(b.JobNo, N'-') AS JobNo, COALESCE(NULLIF(b.MaterialDescription, N''), N'-') AS MaterialDescription,
           CASE WHEN q.Qty <> 0 THEN CONCAT(FORMAT(q.Qty, '0.##'), N' ', u1.UnitTypeName) ELSE N'-' END AS Quantity, CASE WHEN q.Wt <> 0 THEN CONCAT(FORMAT(q.Wt, '0.##'), N' ', u2.UnitTypeName) ELSE N'-' END AS Weight,
           ISNULL(c.Rec, 0) AS ReceiptableAmount, ISNULL(c.NonRec, 0) AS NonReceiptableAmount, ISNULL(c.Transport, 0) AS TransportAmount, ISNULL(c.Agency, 0) AS AgencyCommission,
           ISNULL(b.BillAmount, 0) AS TotalAmount, ISNULL(b.SpecialDiscount, 0) AS Deduction, n.Net AS NetAmount, n.Net - r.Received AS DueAmount, ISNULL(v.VoucherNo, N'') AS VoucherNo
    FROM #Page k
    INNER JOIN dbo.CF_BillEntry b ON b.TC = k.TC
    CROSS APPLY (SELECT ISNULL(b.BillAmount, 0) - ISNULL(b.SpecialDiscount, 0) AS Net) n
    OUTER APPLY (SELECT TOP (1) x.Quntity1, x.Unit1, x.Quntity2, x.Unit2 FROM dbo.Sep_Documentation x WHERE x.JobNo = b.JobNo) d
    CROSS APPLY (SELECT COALESCE(b.Quantity, d.Quntity1) AS Qty, COALESCE(b.DocWeight, d.Quntity2) AS Wt) q
    OUTER APPLY (SELECT TOP (1) x.UnitTypeName FROM dbo.RMG_Prod_Def_UnitType x WHERE x.UnitTypID = COALESCE(NULLIF(b.QUnitTypeID, N''), d.Unit1)) u1
    OUTER APPLY (SELECT TOP (1) x.UnitTypeName FROM dbo.RMG_Prod_Def_UnitType x WHERE x.UnitTypID = COALESCE(NULLIF(b.WUnitTypeID, N''), d.Unit2)) u2
    OUTER APPLY (SELECT SUM(CASE WHEN x.IsReceiptable = 4 THEN x.BillAmount END) AS Rec, SUM(CASE WHEN x.IsReceiptable = 6 THEN x.BillAmount END) AS NonRec, SUM(CASE WHEN x.IsReceiptable = 7 THEN x.BillAmount END) AS Transport,
                        SUM(CASE WHEN x.IsReceiptable IN (2, 8, 9) THEN x.BillAmount END) AS Agency FROM #Charge x WHERE x.BillNo = b.BillNo) c
    OUTER APPLY (SELECT ISNULL(SUM(x.Amount), 0) AS Received FROM dbo.PaymentReceiveDetails x WHERE x.InvoiceNo = b.BillNo) r
    OUTER APPLY dbo.fn_Acc_SourceVoucher(N'BILL', b.BillNo) v
    ORDER BY k.Seq;
END
GO

PRINT 'SP_Dashboard_CashBankSummary';
GO
/* Dashboard > Accounts > Cash & Bank (cb). Changed: same posting rule and end date as the reports,
   current liabilities = 203 and trade payable = 203001 as in the Chart of Accounts,
   unbalanced vouchers are included by default so the tab matches the reports. */
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE [dbo].[SP_Dashboard_CashBankSummary]
    @FromDate DATE = NULL,
    @ToDate DATE = NULL,
    @BranchCode NVARCHAR(50) = '',
    @ExcludeUnbalanced BIT = 0 -- 1 = Exclude unbalanced journals (Dr != Cr), 0 = Include all
AS
BEGIN
    SET NOCOUNT ON;

    IF @FromDate IS NULL SET @FromDate = DATEADD(MONTH, -3, CAST(GETDATE() AS DATE));
    IF @ToDate IS NULL SET @ToDate = CAST(GETDATE() AS DATE);
    IF @FromDate > @ToDate 
    BEGIN 
        DECLARE @Tmp DATE = @FromDate; 
        SET @FromDate = @ToDate; 
        SET @ToDate = @Tmp; 
    END;

    SET @BranchCode = LTRIM(RTRIM(ISNULL(@BranchCode, '')));
    IF @BranchCode = 'ALL' SET @BranchCode = '';

    ---------------------------------------------------------------------
    -- 0. UNBALANCED VOUCHERS FILTER (Dr <> Cr)
    -- ===================================================================
    -- যে সকল জার্নালে ডেবিট এবং ক্রেডিট অসমান (Debit != Credit), সেগুলোকে এখানে 
    -- ফিল্টার করা হচ্ছে। 
    --
    -- আপনি যদি ভবিষ্যতে সব ভাউচার অন্তর্ভুক্ত করে সব ডাটা পেতে চান, তাহলে:
    -- অপশন ১: নিচে 'INSERT INTO #UnbalancedVouchers...' ব্লকটি কমেন্ট (--) করে দিন।
    -- অপশন ২: অথবা এক্সিকিউট করার সময় @ExcludeUnbalanced = 0 পাস করুন।
    ---------------------------------------------------------------------
    CREATE TABLE #UnbalancedVouchers (
        VoucherEntryCodeNo NVARCHAR(100) PRIMARY KEY
    );

    /* >>> [START: UNBALANCED VOUCHERS INSERT BLOCK] <<<
       ভবিষ্যতে আনব্যালান্সড জার্নাল বাদ না দিয়ে সব ডাটা পেতে চাইলে নিচের ৫টি লাইনের 
       শুরুতে '--' (কমেন্ট) করে দিন:
    */
    IF @ExcludeUnbalanced = 1
    BEGIN
        INSERT INTO #UnbalancedVouchers (VoucherEntryCodeNo)
        SELECT ved.VoucherEntryCodeNo
        FROM dbo.Acc_VoucherEntryDetails ved WITH (NOLOCK)
        GROUP BY ved.VoucherEntryCodeNo
        HAVING ABS(SUM(ved.DebitAmount) - SUM(ved.CreditAmount)) > 0.01;
    END;
    /* >>> [END: UNBALANCED VOUCHERS INSERT BLOCK] <<< */

    ---------------------------------------------------------------------
    -- 1. All Cash & Bank Ledger Accounts from Database
    ---------------------------------------------------------------------
    SELECT 
        gl.GeneralLedgerCodeNo AS AccCode,
        gl.GeneralLedgerName AS RawAccName,
        CASE 
            WHEN gl.GeneralLedgerCodeNo LIKE '10200400003%' THEN 'Bank' 
            ELSE 'Cash' 
        END AS AccType,
        CASE 
            WHEN gl.GeneralLedgerCodeNo LIKE '10200400003%' AND bank.BankName IS NOT NULL
                THEN bank.BankName + ' (' + gl.GeneralLedgerName + ')'
            ELSE gl.GeneralLedgerName
        END AS AccName,
        CASE 
            WHEN gl.GeneralLedgerName LIKE '%Pangoan%' THEN 'Pangaon Division'
            WHEN gl.GeneralLedgerName LIKE '%Benalpole%' THEN 'Benapole'
            WHEN gl.GeneralLedgerName LIKE '%Comilla%' THEN 'Comilla'
            ELSE ISNULL(br.BranchName, 'Head Office')
        END AS Branch
    INTO #Accs
    FROM dbo.Acc_GeneralLedger gl WITH (NOLOCK)
    LEFT JOIN (
        SELECT bai.AccountNO, bi.BankName, bai.AccountName, bai.BranchID
        FROM dbo.Core_BankAccountInformation bai WITH (NOLOCK)
        LEFT JOIN dbo.SALES_Def_BankInfo bi WITH (NOLOCK) ON bi.BankID = bai.BankID
    ) bank ON bank.AccountNO = gl.GeneralLedgerName
    LEFT JOIN dbo.Core_Branch br WITH (NOLOCK) ON RIGHT('00' + LTRIM(RTRIM(br.BranchCode)), 3) = bank.BranchID
    WHERE gl.GeneralLedgerCodeNo LIKE '102004%';

    CREATE CLUSTERED INDEX IX_Accs ON #Accs(AccCode);

    ---------------------------------------------------------------------
    -- 2. Opening Balance before @FromDate
    -- Note: Bank accounts are central company treasury accounts where funds are deposited
    -- at Head Office and disbursed across branches; therefore, Bank accounts evaluate company-wide
    -- to prevent artificial negative branch balances.
    ---------------------------------------------------------------------
    SELECT 
        t.AccCode,
        SUM(t.NetBal) AS OpeningBal
    INTO #Op
    FROM (
        SELECT 
            ob.GeneralLedgerCodeNo AS AccCode,
            SUM(CASE WHEN ob.TrType = 'Dr' THEN ISNULL(ob.OpeningBalance, 0) ELSE -ISNULL(ob.OpeningBalance, 0) END) AS NetBal
        FROM dbo.Acc_Company_Opening_Balance ob WITH (NOLOCK)
        WHERE ob.DeletedAt IS NULL 
          AND ob.GeneralLedgerCodeNo LIKE '102004%'
          AND (@BranchCode = '' OR ob.BranchCode = @BranchCode OR ob.GeneralLedgerCodeNo LIKE '10200400003%')
        GROUP BY ob.GeneralLedgerCodeNo
        
        UNION ALL
        
        SELECT 
            ved.AccCode,
            SUM(CASE WHEN ved.TrType = 'Dr' THEN ved.DebitAmount ELSE -ved.CreditAmount END) AS NetBal
        FROM dbo.Acc_VoucherEntryDetails ved WITH (NOLOCK)
        JOIN dbo.Acc_VoucherEntry ve WITH (NOLOCK) ON ve.VoucherEntryCodeNo = ved.VoucherEntryCodeNo
        WHERE ved.AccCode LIKE '102004%'
          AND ve.IsApproved IN ('Y', '1', 'Approved', 'Posted') AND (ve.IsActive IS NULL OR ve.IsActive NOT IN ('0', 'N'))
          AND ve.VoucherDate < @FromDate
          AND (@BranchCode = '' OR ve.BranchCode = @BranchCode OR ved.AccCode LIKE '10200400003%')
          AND NOT EXISTS (SELECT 1 FROM #UnbalancedVouchers uv WHERE uv.VoucherEntryCodeNo = ve.VoucherEntryCodeNo)
        GROUP BY ved.AccCode
    ) t
    GROUP BY t.AccCode;

    CREATE CLUSTERED INDEX IX_Op ON #Op(AccCode);

    ---------------------------------------------------------------------
    -- 3. Period Transactions between @FromDate and @ToDate
    ---------------------------------------------------------------------
    SELECT 
        ved.AccCode,
        SUM(ved.DebitAmount) AS PeriodDebit,
        SUM(ved.CreditAmount) AS PeriodCredit
    INTO #Period
    FROM dbo.Acc_VoucherEntryDetails ved WITH (NOLOCK)
    JOIN dbo.Acc_VoucherEntry ve WITH (NOLOCK) ON ve.VoucherEntryCodeNo = ved.VoucherEntryCodeNo
    WHERE ved.AccCode LIKE '102004%'
      AND ve.IsApproved IN ('Y', '1', 'Approved', 'Posted') AND (ve.IsActive IS NULL OR ve.IsActive NOT IN ('0', 'N'))
      AND ve.VoucherDate >= @FromDate AND ve.VoucherDate < DATEADD(DAY, 1, @ToDate)
      AND (@BranchCode = '' OR ve.BranchCode = @BranchCode OR ved.AccCode LIKE '10200400003%')
      AND NOT EXISTS (SELECT 1 FROM #UnbalancedVouchers uv WHERE uv.VoucherEntryCodeNo = ve.VoucherEntryCodeNo)
    GROUP BY ved.AccCode;

    CREATE CLUSTERED INDEX IX_Period ON #Period(AccCode);

    ---------------------------------------------------------------------
    -- 4. Consolidated Cash & Bank Balances (Includes ALL Accounts from DB)
    ---------------------------------------------------------------------
    SELECT 
        a.AccType,
        a.AccCode,
        a.AccName,
        a.Branch,
        ISNULL(op.OpeningBal, 0) AS Opening,
        ISNULL(p.PeriodDebit, 0) AS Receipts,
        ISNULL(p.PeriodCredit, 0) AS Payments,
        ISNULL(op.OpeningBal, 0) + ISNULL(p.PeriodDebit, 0) - ISNULL(p.PeriodCredit, 0) AS Closing
    INTO #Balances
    FROM #Accs a
    LEFT JOIN #Op op ON op.AccCode = a.AccCode
    LEFT JOIN #Period p ON p.AccCode = a.AccCode;

    ---------------------------------------------------------------------
    -- 5. General Ledger Overview Metrics (Trial Balance, Assets, Liab, Working Capital)
    ---------------------------------------------------------------------
    DECLARE @CashBal NUMERIC(18,2) = 0, @BankBal NUMERIC(18,2) = 0;
    DECLARE @TotalReceipts NUMERIC(18,2) = 0, @TotalPayments NUMERIC(18,2) = 0;

    SELECT 
        @CashBal = ISNULL(SUM(CASE WHEN AccType = 'Cash' THEN Closing ELSE 0 END), 0),
        @BankBal = ISNULL(SUM(CASE WHEN AccType = 'Bank' THEN Closing ELSE 0 END), 0),
        @TotalReceipts = ISNULL(SUM(Receipts), 0),
        @TotalPayments = ISNULL(SUM(Payments), 0)
    FROM #Balances;

    -- Trial Balance & Balance Sheet balances as of @ToDate
    DECLARE @ClosingDr NUMERIC(18,2) = 0, @ClosingCr NUMERIC(18,2) = 0;
    DECLARE @TotalAssets NUMERIC(18,2) = 0, @TotalLiabilities NUMERIC(18,2) = 0;
    DECLARE @CurrentAssets NUMERIC(18,2) = 0, @CurrentLiabilities NUMERIC(18,2) = 0;
    DECLARE @TradeReceivable NUMERIC(18,2) = 0, @TradePayable NUMERIC(18,2) = 0;

    WITH AllLedgersClosing AS (
        SELECT 
            gl.GeneralLedgerCodeNo,
            LEFT(gl.GeneralLedgerCodeNo, 1) AS RootGroup,
            LEFT(gl.GeneralLedgerCodeNo, 3) AS ControlGroup,
            LEFT(gl.GeneralLedgerCodeNo, 6) AS SubControlGroup,
            SUM(t.Dr) AS TotalDr,
            SUM(t.Cr) AS TotalCr
        FROM dbo.Acc_GeneralLedger gl WITH (NOLOCK)
        JOIN (
            SELECT 
                ob.GeneralLedgerCodeNo,
                CASE WHEN ob.TrType = 'Dr' THEN ISNULL(ob.OpeningBalance, 0) ELSE 0 END AS Dr,
                CASE WHEN ob.TrType = 'Cr' THEN ISNULL(ob.OpeningBalance, 0) ELSE 0 END AS Cr
            FROM dbo.Acc_Company_Opening_Balance ob WITH (NOLOCK)
            WHERE ob.DeletedAt IS NULL
              AND (@BranchCode = '' OR ob.BranchCode = @BranchCode OR ob.GeneralLedgerCodeNo LIKE '10200400003%')

            UNION ALL

            SELECT 
                ved.AccCode AS GeneralLedgerCodeNo,
                ved.DebitAmount AS Dr,
                ved.CreditAmount AS Cr
            FROM dbo.Acc_VoucherEntryDetails ved WITH (NOLOCK)
            JOIN dbo.Acc_VoucherEntry ve WITH (NOLOCK) ON ve.VoucherEntryCodeNo = ved.VoucherEntryCodeNo
            WHERE ve.IsApproved IN ('Y', '1', 'Approved', 'Posted') AND (ve.IsActive IS NULL OR ve.IsActive NOT IN ('0', 'N'))
              AND ve.VoucherDate < DATEADD(DAY, 1, @ToDate)
              AND (@BranchCode = '' OR ve.BranchCode = @BranchCode OR ved.AccCode LIKE '10200400003%')
              AND NOT EXISTS (SELECT 1 FROM #UnbalancedVouchers uv WHERE uv.VoucherEntryCodeNo = ve.VoucherEntryCodeNo)
        ) t ON t.GeneralLedgerCodeNo = gl.GeneralLedgerCodeNo
        GROUP BY gl.GeneralLedgerCodeNo
    )
    SELECT 
        @ClosingDr = ISNULL(SUM(CASE WHEN TotalDr - TotalCr > 0 THEN TotalDr - TotalCr ELSE 0 END), 0),
        @ClosingCr = ISNULL(SUM(CASE WHEN TotalCr - TotalDr > 0 THEN TotalCr - TotalDr ELSE 0 END), 0),
        @TotalAssets = ISNULL(SUM(CASE WHEN RootGroup = '1' AND (ControlGroup = '102' OR ControlGroup = '101') THEN TotalDr - TotalCr ELSE 0 END), 0),
        @TotalLiabilities = ISNULL(SUM(CASE WHEN RootGroup = '2' THEN TotalCr - TotalDr ELSE 0 END), 0),
        @CurrentAssets = ISNULL(SUM(CASE WHEN ControlGroup = '102' THEN TotalDr - TotalCr ELSE 0 END), 0),
        @CurrentLiabilities = ISNULL(SUM(CASE WHEN ControlGroup = '203' THEN TotalCr - TotalDr ELSE 0 END), 0),
        @TradeReceivable = ISNULL(SUM(CASE WHEN SubControlGroup = '102001' THEN TotalDr - TotalCr ELSE 0 END), 0),
        @TradePayable = ISNULL(SUM(CASE WHEN SubControlGroup = '203001' THEN TotalCr - TotalDr ELSE 0 END), 0)
    FROM AllLedgersClosing;

    -- Period Net Profit / Revenue / Expense in the selected filtered period
    DECLARE @NetProfit NUMERIC(18,2) = 0, @TotalRevenue NUMERIC(18,2) = 0, @TotalExpense NUMERIC(18,2) = 0;
    SELECT 
        @NetProfit = ISNULL(SUM(CASE WHEN LEFT(ved.AccCode, 1) = '4' THEN (ved.CreditAmount - ved.DebitAmount)
                                     WHEN LEFT(ved.AccCode, 1) = '3' THEN -(ved.DebitAmount - ved.CreditAmount)
                                     ELSE 0 END), 0),
        @TotalRevenue = ISNULL(SUM(CASE WHEN LEFT(ved.AccCode, 1) = '4' THEN (ved.CreditAmount - ved.DebitAmount) ELSE 0 END), 0),
        @TotalExpense = ISNULL(SUM(CASE WHEN LEFT(ved.AccCode, 1) = '3' THEN (ved.DebitAmount - ved.CreditAmount) ELSE 0 END), 0)
    FROM dbo.Acc_VoucherEntryDetails ved WITH (NOLOCK)
    JOIN dbo.Acc_VoucherEntry ve WITH (NOLOCK) ON ve.VoucherEntryCodeNo = ved.VoucherEntryCodeNo
    WHERE ve.IsApproved IN ('Y', '1', 'Approved', 'Posted') AND (ve.IsActive IS NULL OR ve.IsActive NOT IN ('0', 'N'))
      AND ve.VoucherDate >= @FromDate AND ve.VoucherDate < DATEADD(DAY, 1, @ToDate)
      AND (@BranchCode = '' OR ve.BranchCode = @BranchCode)
      AND NOT EXISTS (SELECT 1 FROM #UnbalancedVouchers uv WHERE uv.VoucherEntryCodeNo = ve.VoucherEntryCodeNo);

    -- Derived Ratios
    DECLARE @WorkingCapital NUMERIC(18,2) = @CurrentAssets - @CurrentLiabilities;
    DECLARE @CurrentRatio NUMERIC(18,2) = CASE WHEN @CurrentLiabilities > 0 THEN ROUND(@CurrentAssets / @CurrentLiabilities, 2) ELSE 0 END;
    DECLARE @QuickRatio NUMERIC(18,2) = CASE WHEN @CurrentLiabilities > 0 THEN ROUND((@CashBal + @BankBal + @TradeReceivable) / @CurrentLiabilities, 2) ELSE 0 END;
    DECLARE @NetProfitMargin NUMERIC(18,1) = CASE WHEN @TotalRevenue > 0 THEN ROUND((@NetProfit / @TotalRevenue) * 100.0, 1) ELSE 0.0 END;
    DECLARE @IsTrialBalanced BIT = CASE WHEN ABS(@ClosingDr - @ClosingCr) < 1.0 THEN 1 ELSE 0 END;
    DECLARE @TrialBalanceDiff NUMERIC(18,2) = ABS(@ClosingDr - @ClosingCr);

    ---------------------------------------------------------------------
    -- RESULT SET 1: 6 KPIs & 5 Minis
    ---------------------------------------------------------------------
    SELECT 
        @CashBal AS CashInHand,
        @BankBal AS BankBalance,
        @ClosingDr AS TrialBalanceTotal,
        @IsTrialBalanced AS IsTrialBalanced,
        @TrialBalanceDiff AS TrialBalanceDiff,
        @NetProfit AS NetProfit,
        @TotalRevenue AS TotalRevenue,
        @TotalExpense AS TotalExpense,
        @TotalAssets AS TotalAssets,
        @TotalLiabilities AS TotalLiabilities,
        @CurrentAssets AS CurrentAssets,
        @CurrentLiabilities AS CurrentLiabilities,
        @CurrentRatio AS CurrentRatio,
        @TradeReceivable AS TradeReceivable,
        @TradePayable AS TradePayable,
        @WorkingCapital AS WorkingCapital,
        @QuickRatio AS QuickRatio,
        @NetProfitMargin AS NetProfitMargin,
        @TotalReceipts AS TotalReceipts,
        @TotalPayments AS TotalPayments,
        (@TotalReceipts - @TotalPayments) AS NetCashBankFlow;

    ---------------------------------------------------------------------
    -- RESULT SET 2: Cash & Bank Composition (a_ch1 Doughnut)
    ---------------------------------------------------------------------
    SELECT 'Cash in Hand' AS Label, 'Cash' AS AccType, CASE WHEN @CashBal < 0 THEN 0 ELSE @CashBal END AS Amount
    UNION ALL
    SELECT 'Bank' AS Label, 'Bank' AS AccType, CASE WHEN @BankBal < 0 THEN 0 ELSE @BankBal END AS Amount;

    ---------------------------------------------------------------------
    -- 6. Month Sequence CTE for Chart Trends (dynamically covers all filtered months)
    ---------------------------------------------------------------------
    ;WITH MonthsCTE AS (
        SELECT 
            DATEFROMPARTS(YEAR(@FromDate), MONTH(@FromDate), 1) AS MonthStart,
            EOMONTH(DATEFROMPARTS(YEAR(@FromDate), MONTH(@FromDate), 1)) AS MonthEnd
        UNION ALL
        SELECT 
            DATEADD(MONTH, 1, MonthStart),
            EOMONTH(DATEADD(MONTH, 1, MonthStart))
        FROM MonthsCTE
        WHERE DATEADD(MONTH, 1, MonthStart) <= @ToDate
    ),
    AllCashBankVouchers AS (
        SELECT 
            CASE WHEN ob.GeneralLedgerCodeNo LIKE '10200400003%' THEN 'Bank' ELSE 'Cash' END AS AccType,
            CAST('2000-01-01' AS DATE) AS VDate,
            CASE WHEN ob.TrType = 'Dr' THEN ISNULL(ob.OpeningBalance, 0) ELSE -ISNULL(ob.OpeningBalance, 0) END AS NetBal
        FROM dbo.Acc_Company_Opening_Balance ob WITH (NOLOCK)
        WHERE ob.DeletedAt IS NULL AND ob.GeneralLedgerCodeNo LIKE '102004%'
          AND (@BranchCode = '' OR ob.BranchCode = @BranchCode OR ob.GeneralLedgerCodeNo LIKE '10200400003%')

        UNION ALL

        SELECT 
            CASE WHEN ved.AccCode LIKE '10200400003%' THEN 'Bank' ELSE 'Cash' END AS AccType,
            CAST(ve.VoucherDate AS DATE) AS VDate,
            ved.DebitAmount - ved.CreditAmount AS NetBal
        FROM dbo.Acc_VoucherEntryDetails ved WITH (NOLOCK)
        JOIN dbo.Acc_VoucherEntry ve WITH (NOLOCK) ON ve.VoucherEntryCodeNo = ved.VoucherEntryCodeNo
        WHERE ved.AccCode LIKE '102004%'
          AND ve.IsApproved IN ('Y', '1', 'Approved', 'Posted') AND (ve.IsActive IS NULL OR ve.IsActive NOT IN ('0', 'N'))
          AND (@BranchCode = '' OR ve.BranchCode = @BranchCode OR ved.AccCode LIKE '10200400003%')
          AND NOT EXISTS (SELECT 1 FROM #UnbalancedVouchers uv WHERE uv.VoucherEntryCodeNo = ve.VoucherEntryCodeNo)
    )
    ---------------------------------------------------------------------
    -- RESULT SET 3: Cash + Bank Trend by Month (a_ch2 Month-End Stacked Bar)
    ---------------------------------------------------------------------
    SELECT 
        FORMAT(m.MonthStart, 'yyyy-MM') AS MonthKey,
        FORMAT(m.MonthStart, 'MMM yy') AS MonthLabel,
        CASE WHEN ISNULL(SUM(CASE WHEN v.AccType = 'Cash' AND v.VDate <= (CASE WHEN m.MonthEnd > @ToDate THEN @ToDate ELSE m.MonthEnd END) THEN v.NetBal ELSE 0 END), 0) < 0 
             THEN 0 
             ELSE ISNULL(SUM(CASE WHEN v.AccType = 'Cash' AND v.VDate <= (CASE WHEN m.MonthEnd > @ToDate THEN @ToDate ELSE m.MonthEnd END) THEN v.NetBal ELSE 0 END), 0) 
        END AS CashAmount,
        CASE WHEN ISNULL(SUM(CASE WHEN v.AccType = 'Bank' AND v.VDate <= (CASE WHEN m.MonthEnd > @ToDate THEN @ToDate ELSE m.MonthEnd END) THEN v.NetBal ELSE 0 END), 0) < 0 
             THEN 0 
             ELSE ISNULL(SUM(CASE WHEN v.AccType = 'Bank' AND v.VDate <= (CASE WHEN m.MonthEnd > @ToDate THEN @ToDate ELSE m.MonthEnd END) THEN v.NetBal ELSE 0 END), 0) 
        END AS BankAmount,
        ISNULL(SUM(CASE WHEN v.VDate <= (CASE WHEN m.MonthEnd > @ToDate THEN @ToDate ELSE m.MonthEnd END) THEN v.NetBal ELSE 0 END), 0) AS TotalAmount
    FROM MonthsCTE m
    -- PERF: pre-aggregate per account type + day before the month cross join (same sums, far fewer rows)
    CROSS JOIN (SELECT AccType, VDate, SUM(NetBal) AS NetBal FROM AllCashBankVouchers GROUP BY AccType, VDate) v
    GROUP BY m.MonthStart, m.MonthEnd
    ORDER BY m.MonthStart
    OPTION (MAXRECURSION 365);

    ---------------------------------------------------------------------
    -- RESULT SET 4: Income vs Expense Monthly (a_ch3 Bar Chart covering all filtered months)
    ---------------------------------------------------------------------
    -- PERF: aggregate monthly income/expense ONCE into a temp table (the CTE joined on FORMAT()
    --       was being re-evaluated for every month -> N full scans of voucher details)
    SELECT
        DATEFROMPARTS(YEAR(ve.VoucherDate), MONTH(ve.VoucherDate), 1) AS MonthStart,
        ISNULL(SUM(CASE WHEN LEFT(ved.AccCode, 1) = '4' THEN ved.CreditAmount - ved.DebitAmount ELSE 0 END), 0) AS Revenue,
        ISNULL(SUM(CASE WHEN LEFT(ved.AccCode, 1) = '3' THEN ved.DebitAmount - ved.CreditAmount ELSE 0 END), 0) AS Expense
    INTO #MonthlyIE
    FROM dbo.Acc_VoucherEntryDetails ved WITH (NOLOCK)
    JOIN dbo.Acc_VoucherEntry ve WITH (NOLOCK) ON ve.VoucherEntryCodeNo = ved.VoucherEntryCodeNo
    WHERE ve.IsApproved IN ('Y', '1', 'Approved', 'Posted') AND (ve.IsActive IS NULL OR ve.IsActive NOT IN ('0', 'N'))
      AND ve.VoucherDate >= @FromDate AND ve.VoucherDate < DATEADD(DAY, 1, @ToDate)
      AND (@BranchCode = '' OR ve.BranchCode = @BranchCode)
      AND NOT EXISTS (SELECT 1 FROM #UnbalancedVouchers uv WHERE uv.VoucherEntryCodeNo = ve.VoucherEntryCodeNo)
    GROUP BY DATEFROMPARTS(YEAR(ve.VoucherDate), MONTH(ve.VoucherDate), 1);
    ;WITH MonthsCTE AS (
        SELECT 
            DATEFROMPARTS(YEAR(@FromDate), MONTH(@FromDate), 1) AS MonthStart,
            EOMONTH(DATEFROMPARTS(YEAR(@FromDate), MONTH(@FromDate), 1)) AS MonthEnd
        UNION ALL
        SELECT 
            DATEADD(MONTH, 1, MonthStart),
            EOMONTH(DATEADD(MONTH, 1, MonthStart))
        FROM MonthsCTE
        WHERE DATEADD(MONTH, 1, MonthStart) <= @ToDate
    )
    SELECT 
        FORMAT(m.MonthStart, 'yyyy-MM') AS MonthKey,
        FORMAT(m.MonthStart, 'MMM yy') AS MonthLabel,
        ISNULL(ie.Revenue, 0) AS Revenue,
        ISNULL(ie.Expense, 0) AS Expense,
        ISNULL(ie.Revenue, 0) - ISNULL(ie.Expense, 0) AS NetProfit
    FROM MonthsCTE m
    LEFT JOIN #MonthlyIE ie ON ie.MonthStart = m.MonthStart
    ORDER BY m.MonthStart
    OPTION (MAXRECURSION 365);

    ---------------------------------------------------------------------
    -- RESULT SET 5: Grid Detail Rows (a_g) - Every single account from DB
    ---------------------------------------------------------------------
    SELECT 
        ROW_NUMBER() OVER (ORDER BY AccType, Closing DESC, AccCode) AS SN,
        AccType,
        Branch,
        AccCode,
        AccName,
        Opening,
        Receipts,
        Payments,
        Closing
    FROM #Balances
    ORDER BY AccType, Closing DESC, AccCode;

    DROP TABLE #Accs;
    DROP TABLE #Op;
    DROP TABLE #Period;
    DROP TABLE #Balances;
    DROP TABLE #UnbalancedVouchers;
    DROP TABLE #MonthlyIE;
END;
GO

PRINT 'SP_Dashboard_IncomeStatementSummary';
GO
/* Dashboard > Accounts > Income Statement (is). Totals come from Rpt_proc_IncomeStatementReportF2.
   Changed: the monthly trend uses the same posted vouchers as the report. */
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE [dbo].[SP_Dashboard_IncomeStatementSummary]
    @FromDate DATE = NULL,
    @ToDate DATE = NULL,
    @BranchCode NVARCHAR(50) = '',
    @Main_CompanyCode NVARCHAR(50) = ''
AS
BEGIN
    SET NOCOUNT ON;
    SET TRANSACTION ISOLATION LEVEL READ UNCOMMITTED;

    IF @FromDate IS NULL SET @FromDate = DATEADD(MONTH, -3, CAST(GETDATE() AS DATE));
    IF @ToDate IS NULL SET @ToDate = CAST(GETDATE() AS DATE);
    SET @BranchCode = LTRIM(RTRIM(ISNULL(@BranchCode, '')));
    IF @BranchCode = 'All' SET @BranchCode = '';
    SET @Main_CompanyCode = LTRIM(RTRIM(ISNULL(@Main_CompanyCode, '')));
    IF @Main_CompanyCode = '0' OR @Main_CompanyCode = 'All' SET @Main_CompanyCode = '';

    DECLARE @FromDateD  DATE = CAST(@FromDate AS DATE);
    DECLARE @ToDateExcl DATE = DATEADD(DAY, 1, CAST(@ToDate AS DATE));

    ------------------------------------------------------------------
    -- 1. Execute Rpt_proc_IncomeStatementReportF2 into Temp Table
    ------------------------------------------------------------------
    CREATE TABLE #IS
    (
        [Level] INT,
        Code NVARCHAR(50),
        ParticularName NVARCHAR(250),
        Particulars NVARCHAR(320),
        ParentCode NVARCHAR(50),
        Section NVARCHAR(20),
        Debit NUMERIC(18,2),
        Credit NUMERIC(18,2),
        Amount NUMERIC(18,2),
        IsTotal BIT,
        BranchCode NVARCHAR(50)
    );

    INSERT INTO #IS
    EXEC dbo.Rpt_proc_IncomeStatementReportF2
        @Main_CompanyCode = @Main_CompanyCode,
        @BranchCode = @BranchCode,
        @FromDate = @FromDate,
        @ToDate = @ToDate;

    ------------------------------------------------------------------
    -- Calculations for KPIs (Matching Income Statement Report)
    ------------------------------------------------------------------
    DECLARE @TotalRev NUMERIC(18,2) = ISNULL((SELECT Amount FROM #IS WHERE Section = 'Income' AND IsTotal = 1), 0);
    DECLARE @OpRev NUMERIC(18,2) = ISNULL((SELECT SUM(Amount) FROM #IS WHERE Section = 'Income' AND [Level] = 2 AND (Code = '401' OR Code LIKE '401%')), 0);
    IF @OpRev = 0 SET @OpRev = @TotalRev;
    DECLARE @NonOpRev NUMERIC(18,2) = @TotalRev - @OpRev;

    DECLARE @DirectExp NUMERIC(18,2) = ISNULL((SELECT SUM(Amount) FROM #IS WHERE Section = 'Expense' AND [Level] = 2 AND (Code = '301' OR Code LIKE '301%' OR Code = '305' OR Code LIKE '305%')), 0);
    DECLARE @IndirectExp NUMERIC(18,2) = ISNULL((SELECT SUM(Amount) FROM #IS WHERE Section = 'Expense' AND [Level] = 2 AND (Code = '302' OR Code LIKE '302%')), 0);
    DECLARE @FinCost NUMERIC(18,2) = ISNULL((SELECT SUM(Amount) FROM #IS WHERE Section = 'Expense' AND [Level] = 2 AND (Code = '303' OR Code LIKE '303%')), 0);
    DECLARE @TaxExp NUMERIC(18,2) = ISNULL((SELECT SUM(Amount) FROM #IS WHERE Section = 'Expense' AND [Level] = 2 AND (Code = '304' OR Code LIKE '304%')), 0);

    DECLARE @TotalExp NUMERIC(18,2) = ISNULL((SELECT Amount FROM #IS WHERE Section = 'Expense' AND IsTotal = 1), 0);
    IF @DirectExp = 0 AND @IndirectExp = 0 AND @TotalExp > 0
    BEGIN
        SET @DirectExp = @TotalExp;
    END

    DECLARE @GrossProfit NUMERIC(18,2) = @OpRev - @DirectExp;
    DECLARE @NetProfit NUMERIC(18,2) = @TotalRev - @TotalExp;

    ---------------------------------------------------------------------
    -- RESULT SET 1: KPIs
    ---------------------------------------------------------------------
    SELECT 
        @TotalRev AS TotalRevenue,
        @OpRev AS OperatingRevenue,
        @NonOpRev AS NonOperatingRevenue,
        @DirectExp AS DirectExpenses,
        @GrossProfit AS GrossProfit,
        @IndirectExp AS IndirectExpenses,
        @FinCost AS FinanceCost,
        @TaxExp AS TaxExpense,
        @NetProfit AS NetProfit,
        CASE WHEN @OpRev <> 0 THEN ROUND((@GrossProfit / @OpRev) * 100.0, 2) ELSE 0 END AS GPMarginPct,
        CASE WHEN @TotalRev <> 0 THEN ROUND((@NetProfit / @TotalRev) * 100.0, 2) ELSE 0 END AS NPMarginPct,
        CASE WHEN @OpRev <> 0 THEN ROUND((@DirectExp / @OpRev) * 100.0, 1) ELSE 0 END AS DirectPctOfRevenue;

    ---------------------------------------------------------------------
    -- RESULT SET 2: Expense Composition (Top 7 Expense Heads with Name)
    ---------------------------------------------------------------------
    SELECT TOP 7
        LTRIM(RTRIM(ParticularName)) AS Label,
        Amount
    FROM #IS
    WHERE Section = 'Expense' AND [Level] = 5 AND Amount > 0
    ORDER BY Amount DESC;

    ---------------------------------------------------------------------
    -- RESULT SET 3: Statement Grid Rows (Exact match with Income Statement Report)
    ---------------------------------------------------------------------
    SELECT 
        CASE 
            WHEN IsTotal = 1 THEN ParticularName
            WHEN [Level] = 1 THEN ParticularName
            ELSE Particulars
        END AS Label,
        CASE 
            WHEN [Level] = 1 AND IsTotal = 0 THEN NULL 
            ELSE Amount 
        END AS Amt,
        CASE 
            WHEN @TotalRev <> 0 AND Amount <> 0 AND [Level] > 1 
                THEN ROUND((ABS(Amount) / @TotalRev) * 100.0, 2)
            ELSE NULL 
        END AS Pct,
        CASE 
            WHEN IsTotal = 1 THEN 'total'
            WHEN [Level] = 1 THEN 'head'
            WHEN [Level] = 2 THEN 'sub'
            ELSE 'item'
        END AS Kind,
        [Level],
        Code,
        IsTotal
    FROM #IS;

    ---------------------------------------------------------------------
    -- RESULT SET 4: Monthly Trends (Revenue vs Expense vs Net)
    ---------------------------------------------------------------------
    CREATE TABLE #GlIE (AccCode NVARCHAR(100) COLLATE DATABASE_DEFAULT PRIMARY KEY, IsRev BIT NOT NULL, IsExp BIT NOT NULL);
    INSERT #GlIE (AccCode, IsRev, IsExp)
    SELECT gl.GeneralLedgerCodeNo,
           CASE WHEN gl.GroupLedgerCodeNo IN ('4') OR gl.GroupLedgerCodeNo LIKE '4%' THEN 1 ELSE 0 END,
           CASE WHEN gl.GroupLedgerCodeNo IN ('3') OR gl.GroupLedgerCodeNo LIKE '3%' THEN 1 ELSE 0 END
    FROM dbo.Acc_GeneralLedger gl WITH (NOLOCK)
    WHERE (gl.GroupLedgerCodeNo IN ('3', '4') OR gl.GroupLedgerCodeNo LIKE '3%' OR gl.GroupLedgerCodeNo LIKE '4%');

    SELECT
        FORMAT(m.MonthStart, 'yyyy-MM') AS MonthKey,
        FORMAT(m.MonthStart, 'MMM yy') AS MonthLabel,
        SUM(CASE WHEN m.IsRev = 1 THEN m.SumCr - m.SumDr ELSE 0 END) AS Revenue,
        SUM(CASE WHEN m.IsExp = 1 THEN m.SumDr - m.SumCr ELSE 0 END) AS Expense,
        SUM(CASE WHEN m.IsRev = 1 THEN m.SumCr - m.SumDr ELSE 0 END) -
        SUM(CASE WHEN m.IsExp = 1 THEN m.SumDr - m.SumCr ELSE 0 END) AS NetProfit
    FROM (
        SELECT DATEFROMPARTS(YEAR(ve.VoucherDate), MONTH(ve.VoucherDate), 1) AS MonthStart,
               g.IsRev, g.IsExp,
               SUM(ISNULL(ved.CreditAmount, 0)) AS SumCr,
               SUM(ISNULL(ved.DebitAmount, 0))  AS SumDr
        FROM dbo.fn_Acc_PostedVoucher(@Main_CompanyCode, @BranchCode) ve
        INNER JOIN dbo.Acc_VoucherEntryDetails ved ON ved.VoucherEntryCodeNo = ve.VoucherEntryCodeNo AND (ved.IsActive IS NULL OR ved.IsActive NOT IN ('0', 'N'))
        INNER JOIN #GlIE g ON g.AccCode = ved.AccCode
        WHERE ve.VoucherDate >= @FromDateD AND ve.VoucherDate < @ToDateExcl
        GROUP BY DATEFROMPARTS(YEAR(ve.VoucherDate), MONTH(ve.VoucherDate), 1), g.IsRev, g.IsExp
    ) m
    GROUP BY m.MonthStart
    ORDER BY MonthKey;

    DROP TABLE #GlIE;

    DROP TABLE #IS;
END;
GO

PRINT 'SP_Dashboard_BillEntry';
GO
/* Dashboard > Bill Entry. Changed: collected and due come from the payments received against the bill.
   Before, a bill counted as Paid as soon as its sales voucher existed. */
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE [dbo].[SP_Dashboard_BillEntry]
    @FromDate DATE = NULL,
    @ToDate DATE = NULL,
    @BranchCode NVARCHAR(50) = '',
    @ShipmentMode NVARCHAR(50) = '',
    @Port NVARCHAR(50) = '',
    @CustomerID NVARCHAR(50) = '',
    @JobStatus NVARCHAR(50) = ''
WITH RECOMPILE
AS
BEGIN
    SET NOCOUNT ON;

    IF @FromDate IS NULL SET @FromDate = DATEADD(MONTH, -3, CAST(GETDATE() AS DATE));
    IF @ToDate IS NULL SET @ToDate = CAST(GETDATE() AS DATE);
    SET @BranchCode = LTRIM(RTRIM(ISNULL(@BranchCode, '')));
    SET @ShipmentMode = LTRIM(RTRIM(ISNULL(@ShipmentMode, '')));
    SET @Port = LTRIM(RTRIM(ISNULL(@Port, '')));
    SET @CustomerID = LTRIM(RTRIM(ISNULL(@CustomerID, '')));
    SET @JobStatus = LTRIM(RTRIM(ISNULL(@JobStatus, '')));

    ---------------------------------------------------------------------
    -- 1. Bills in scope
    ---------------------------------------------------------------------
    SELECT 
        b.BillNo,
        b.JobNo,
        b.BillDate,
        b.CustomerID,
        ISNULL(c.CustomerName, 'Unknown') AS CustomerName,
        b.ExpenseTypeID,
        ISNULL(et.ExpenseType, 'Other') AS ExpenseType,
        ISNULL(b.MaterialDescription, '') AS MaterialDescription,
        b.Quantity,
        b.DocWeight,
        b.QUnitTypeID,
        b.WUnitTypeID,
        ISNULL(b.BillAmount, 0) AS GrossBill,
        ISNULL(b.SpecialDiscount, 0) AS SpecialDiscount,
        (ISNULL(b.BillAmount, 0) - ISNULL(b.SpecialDiscount, 0)) AS NetAmount,
        ISNULL(b.MinimumAgencyCommission, 0) AS MinimumAgencyCommission,
        d.Quntity1 AS DocQty,
        d.Quntity2 AS DocWeightVal,
        d.Unit1 AS DocUnit1,
        d.Unit2 AS DocUnit2
    INTO #Bills
    FROM CF_BillEntry b WITH (NOLOCK)
    LEFT JOIN Sep_Documentation d WITH (NOLOCK) ON d.JobNo = b.JobNo
    LEFT JOIN CF_Def_ExpenseType et WITH (NOLOCK) ON et.ExpenseTypeID = b.ExpenseTypeID
    LEFT JOIN Sales_Customer c WITH (NOLOCK) ON c.CustomerID = b.CustomerID
    LEFT JOIN HRM_Employee emp WITH (NOLOCK) 
        ON COALESCE(NULLIF(b.EmployeeId, ''), d.EmployeeId) = emp.EmployeeID 
        OR (LEN(COALESCE(NULLIF(b.EmployeeId, ''), d.EmployeeId)) >= 4 AND emp.EmployeeID LIKE '%' + COALESCE(NULLIF(b.EmployeeId, ''), d.EmployeeId))
    WHERE (b.BillDate >= @FromDate AND b.BillDate <= DATEADD(DAY, 1, @ToDate))
      AND (@CustomerID = '' OR b.CustomerID = @CustomerID)
      AND (@ShipmentMode = '' OR b.ExpenseTypeID = @ShipmentMode)
      AND (
          ISNULL(@BranchCode, '') = '' OR @BranchCode = 'ALL' 
          OR COALESCE(
              emp.BranchCode,
              CASE 
                  WHEN b.JobNo LIKE '%Ctg%' THEN '02'
                  WHEN b.JobNo LIKE '%Dha%' OR b.ExpenseTypeID IN ('0001','0002','0003') THEN '03'
                  WHEN b.JobNo LIKE '%Pangaon%' THEN '04'
                  ELSE '01'
              END
          ) = @BranchCode
      )
      AND (@Port = '' OR d.PortNameId = @Port)
      AND (
          @JobStatus = '' 
          OR d.ShipmentStatus = @JobStatus
          OR (
              CASE 
                  WHEN d.DateOfClearence IS NOT NULL 
                       OR ISNULL(d.ShipmentStatus,'') LIKE '%DELIVER%' 
                       OR ISNULL(d.ShipmentStatus,'') LIKE '%SUCCESS%' 
                       OR d.ShipmentStatus IN ('06', '14') THEN 'Delivered'
                  WHEN d.ETA IS NOT NULL 
                       OR ISNULL(d.BENo,'') <> '' 
                       OR ISNULL(d.ShipmentStatus,'') LIKE '%TRANSIT%' 
                       OR ISNULL(d.ShipmentStatus,'') LIKE '%PROCESSING%' 
                       OR d.ShipmentStatus IN ('01','02','03','04','05','07','08','09','10','11','12','13') THEN 'In Transit'
                  ELSE 'Pending'
              END
          ) = @JobStatus
      );

    CREATE CLUSTERED INDEX IX_Bills_BillNo ON #Bills(BillNo);

    ---------------------------------------------------------------------
    -- 2. Line Items Breakdown (CHC + Expense heads)
    ---------------------------------------------------------------------
    SELECT 
        ch.BillNo,
        SUM(CASE WHEN (ch.BillHead LIKE '%Transport%' OR ch.ChcheadDescription LIKE '%Transport%') THEN ISNULL(ch.BillAmount, 0) ELSE 0 END) AS TransportBill,
        SUM(CASE WHEN (ch.BillHead LIKE '%Agency%' OR ch.ChcheadDescription LIKE '%Agency%') THEN ISNULL(ch.BillAmount, 0) ELSE 0 END) AS AgencyBill,
        SUM(CASE WHEN (ch.BillHead NOT LIKE '%Transport%' AND ch.ChcheadDescription NOT LIKE '%Transport%' 
                      AND ch.BillHead NOT LIKE '%Agency%' AND ch.ChcheadDescription NOT LIKE '%Agency%' 
                      AND LEFT(COALESCE(NULLIF(ch.IsReceiptable,''), h.IsReceiptable), 1) = 'Y') THEN ISNULL(ch.BillAmount, 0) ELSE 0 END) AS Rec,
        SUM(CASE WHEN (ch.BillHead NOT LIKE '%Transport%' AND ch.ChcheadDescription NOT LIKE '%Transport%' 
                      AND ch.BillHead NOT LIKE '%Agency%' AND ch.ChcheadDescription NOT LIKE '%Agency%' 
                      AND LEFT(COALESCE(NULLIF(ch.IsReceiptable,''), h.IsReceiptable), 1) <> 'Y') THEN ISNULL(ch.BillAmount, 0) ELSE 0 END) AS NonRec
    INTO #Chc
    FROM CF_BillEntryDetails_CHCHead ch WITH (NOLOCK)
    JOIN #Bills b ON b.BillNo = ch.BillNo
    LEFT JOIN CustomerHandilingCharge h WITH (NOLOCK) ON h.CHCID = ch.CHCID
    GROUP BY ch.BillNo;

    CREATE CLUSTERED INDEX IX_Chc ON #Chc(BillNo);

    SELECT 
        bed.BillNo,
        SUM(CASE WHEN (bed.BillHead LIKE '%Transport%' OR eh.ExpenseHead LIKE '%Transport%') THEN ISNULL(bed.ExpenseBillAmount, ISNULL(bed.ActualAmount, 0)) ELSE 0 END) AS TransportBill,
        SUM(CASE WHEN (bed.BillHead LIKE '%Agency%' OR eh.ExpenseHead LIKE '%Agency%') THEN ISNULL(bed.ExpenseBillAmount, ISNULL(bed.ActualAmount, 0)) ELSE 0 END) AS AgencyBill,
        SUM(CASE WHEN (bed.BillHead NOT LIKE '%Transport%' AND eh.ExpenseHead NOT LIKE '%Transport%' 
                      AND bed.BillHead NOT LIKE '%Agency%' AND eh.ExpenseHead NOT LIKE '%Agency%' 
                      AND eh.IsReceiptable = 'Y') THEN ISNULL(bed.ExpenseBillAmount, ISNULL(bed.ActualAmount, 0)) ELSE 0 END) AS Rec,
        SUM(CASE WHEN (bed.BillHead NOT LIKE '%Transport%' AND eh.ExpenseHead NOT LIKE '%Transport%' 
                      AND bed.BillHead NOT LIKE '%Agency%' AND eh.ExpenseHead NOT LIKE '%Agency%' 
                      AND (eh.IsReceiptable <> 'Y' OR eh.IsReceiptable IS NULL)) THEN ISNULL(bed.ExpenseBillAmount, ISNULL(bed.ActualAmount, 0)) ELSE 0 END) AS NonRec
    INTO #Exp
    FROM CF_BillEntryDetails bed WITH (NOLOCK)
    JOIN #Bills b ON b.BillNo = bed.BillNo
    LEFT JOIN CF_Def_ExpenseHead eh WITH (NOLOCK) ON eh.ExpenseHeadID = bed.ExpenseHeadID
    GROUP BY bed.BillNo;

    CREATE CLUSTERED INDEX IX_Exp ON #Exp(BillNo);

    ---------------------------------------------------------------------
    -- Combine Detailed Billing Row View
    ---------------------------------------------------------------------
    SELECT 
        b.BillNo,
        b.JobNo,
        b.BillDate,
        b.CustomerName,
        b.ExpenseType,
        b.MaterialDescription,
        CASE 
            WHEN COALESCE(b.Quantity, b.DocQty) IS NOT NULL AND COALESCE(b.Quantity, b.DocQty) <> 0 
            THEN LTRIM(RTRIM(STR(COALESCE(b.Quantity, b.DocQty), 18, 2))) + ' ' + ISNULL(COALESCE(uq.UnitTypeName, uq.ShortName, b.QUnitTypeID, b.DocUnit1), '')
            ELSE '-' 
        END AS Quantity,
        CASE 
            WHEN COALESCE(b.DocWeight, b.DocWeightVal) IS NOT NULL AND COALESCE(b.DocWeight, b.DocWeightVal) <> 0 
            THEN LTRIM(RTRIM(STR(COALESCE(b.DocWeight, b.DocWeightVal), 18, 2))) + ' ' + ISNULL(COALESCE(uw.UnitTypeName, uw.ShortName, b.WUnitTypeID, b.DocUnit2), '')
            ELSE '-' 
        END AS Weight,
        ISNULL(chc.Rec, 0) + ISNULL(ex.Rec, 0) AS ReceiptableAmount,
        ISNULL(chc.NonRec, 0) + ISNULL(ex.NonRec, 0) AS NonReceiptableAmount,
        ISNULL(chc.TransportBill, 0) + ISNULL(ex.TransportBill, 0) AS TransportAmount,
        CASE 
            WHEN (ISNULL(chc.AgencyBill, 0) + ISNULL(ex.AgencyBill, 0)) > 0 
            THEN (ISNULL(chc.AgencyBill, 0) + ISNULL(ex.AgencyBill, 0))
            ELSE b.MinimumAgencyCommission 
        END AS AgencyCommission,
        b.GrossBill AS TotalAmount,
        b.SpecialDiscount AS Deduction,
        b.NetAmount,
        b.NetAmount - ISNULL(pr.Received, 0) AS DueAmount,
        ISNULL(pr.Received, 0) AS CollectedAmount,
        CASE WHEN ISNULL(pr.Received, 0) >= b.NetAmount THEN 'Paid' ELSE 'Due' END AS BillStatus
    INTO #BillFull
    FROM #Bills b
    LEFT JOIN #Chc chc ON chc.BillNo = b.BillNo
    LEFT JOIN #Exp ex ON ex.BillNo = b.BillNo
    OUTER APPLY (SELECT SUM(p.Amount) AS Received FROM dbo.PaymentReceiveDetails p WHERE p.InvoiceNo = b.BillNo) pr
    LEFT JOIN Rmg_Prod_Def_UnitType uq WITH (NOLOCK) ON uq.UnitTypID = COALESCE(b.QUnitTypeID, b.DocUnit1)
    LEFT JOIN Rmg_Prod_Def_UnitType uw WITH (NOLOCK) ON uw.UnitTypID = COALESCE(b.WUnitTypeID, b.DocUnit2);

    ---------------------------------------------------------------------
    -- RESULT SET 1: KPI Summary
    ---------------------------------------------------------------------
    DECLARE @TotalBills INT, @NetServiceValue NUMERIC(18,2), @TotalDue NUMERIC(18,2);
    DECLARE @LastServiceValue NUMERIC(18,2), @LastServiceDate VARCHAR(20), @LastBillNo NVARCHAR(100);
    DECLARE @Collected NUMERIC(18,2), @CollectionRate NUMERIC(18,2), @AvgBillValue NUMERIC(18,2), @TotalComm NUMERIC(18,2), @TotalDed NUMERIC(18,2);

    SELECT 
        @TotalBills = COUNT(*),
        @NetServiceValue = ISNULL(SUM(NetAmount), 0),
        @TotalDue = ISNULL(SUM(DueAmount), 0),
        @Collected = ISNULL(SUM(CollectedAmount), 0),
        @CollectionRate = CASE WHEN SUM(NetAmount) > 0 THEN ROUND((SUM(CollectedAmount) * 100.0) / SUM(NetAmount), 2) ELSE 0 END,
        @AvgBillValue = CASE WHEN COUNT(*) > 0 THEN ISNULL(SUM(NetAmount), 0) / COUNT(*) ELSE 0 END,
        @TotalComm = ISNULL(SUM(AgencyCommission), 0),
        @TotalDed = ISNULL(SUM(Deduction), 0)
    FROM #BillFull;

    SELECT TOP 1 
        @LastServiceValue = NetAmount,
        @LastServiceDate = CONVERT(VARCHAR(10), BillDate, 103),
        @LastBillNo = BillNo
    FROM #BillFull
    ORDER BY BillDate DESC, BillNo DESC;

    SELECT 
        ISNULL(@TotalBills, 0) AS TotalBills,
        ISNULL(@NetServiceValue, 0) AS NetBillValue,
        ISNULL(@TotalDue, 0) AS TotalOutstandingDue,
        ISNULL(@LastServiceValue, 0) AS LastServiceValue,
        ISNULL(@LastServiceDate, '-') AS LastServiceDate,
        ISNULL(@LastBillNo, '-') AS LastBillNo,
        ISNULL(@Collected, 0) AS TotalCollected,
        ISNULL(@CollectionRate, 0) AS CollectionEfficiency,
        ISNULL(@AvgBillValue, 0) AS AvgBillValue,
        ISNULL(@TotalComm, 0) AS AgencyCommission,
        ISNULL(@TotalDed, 0) AS TotalDeductions;

    ---------------------------------------------------------------------
    -- RESULT SET 2: Service Value Composition
    ---------------------------------------------------------------------
    SELECT 
        'Receivable' AS ServiceHead, ISNULL(SUM(ReceiptableAmount), 0) AS Amount FROM #BillFull
    UNION ALL
    SELECT 
        'Non-Receivable' AS ServiceHead, ISNULL(SUM(NonReceiptableAmount), 0) AS Amount FROM #BillFull
    UNION ALL
    SELECT 
        'Transport' AS ServiceHead, ISNULL(SUM(TransportAmount), 0) AS Amount FROM #BillFull
    UNION ALL
    SELECT 
        'Agency Commission' AS ServiceHead, ISNULL(SUM(AgencyCommission), 0) AS Amount FROM #BillFull;

    ---------------------------------------------------------------------
    -- RESULT SET 3: Net Service Value by Shipment Mode
    ---------------------------------------------------------------------
    SELECT 
        ExpenseType AS ModeName,
        ISNULL(SUM(NetAmount), 0) AS TotalBilling,
        COUNT(*) AS BillCount
    FROM #BillFull
    GROUP BY ExpenseType
    ORDER BY TotalBilling DESC;

    ---------------------------------------------------------------------
    -- RESULT SET 4: Collection Status
    ---------------------------------------------------------------------
    SELECT 'Collected' AS StatusName, ISNULL(@Collected, 0) AS Amount
    UNION ALL
    SELECT 'Outstanding' AS StatusName, ISNULL(@TotalDue, 0) AS Amount;

    ---------------------------------------------------------------------
    -- RESULT SET 5: Monthly Billing Trend
    ---------------------------------------------------------------------
    SELECT 
        FORMAT(BillDate, 'yyyy-MM') AS MonthKey,
        FORMAT(BillDate, 'MMM yy') AS MonthLabel,
        ISNULL(SUM(NetAmount), 0) AS BilledAmount,
        ISNULL(SUM(CollectedAmount), 0) AS CollectedAmount,
        ISNULL(SUM(DueAmount), 0) AS DueAmount
    FROM #BillFull
    GROUP BY FORMAT(BillDate, 'yyyy-MM'), FORMAT(BillDate, 'MMM yy')
    ORDER BY MonthKey ASC;

    ---------------------------------------------------------------------
    -- RESULT SET 6: Top Customers by Billing
    ---------------------------------------------------------------------
    SELECT TOP 7
        CustomerName,
        ISNULL(SUM(NetAmount), 0) AS TotalBilled
    FROM #BillFull
    GROUP BY CustomerName
    ORDER BY TotalBilled DESC;

    ---------------------------------------------------------------------
    -- RESULT SET 7: Bill List (Detailed Table like JobBillEntryReport)
    ---------------------------------------------------------------------
    SELECT 
        ROW_NUMBER() OVER (ORDER BY BillDate DESC, BillNo DESC) AS SL,
        BillNo,
        CONVERT(VARCHAR(10), BillDate, 103) AS BillDate,
        JobNo,
        CustomerName,
        ExpenseType,
        MaterialDescription,
        Quantity,
        Weight,
        ReceiptableAmount,
        NonReceiptableAmount,
        TransportAmount,
        AgencyCommission,
        TotalAmount,
        Deduction,
        NetAmount,
        DueAmount,
        CollectedAmount,
        BillStatus
    FROM #BillFull
    ORDER BY BillDate DESC, BillNo DESC;

    DROP TABLE #Bills;
    DROP TABLE #Chc;
    DROP TABLE #Exp;
    DROP TABLE #BillFull;
END;
GO

-- =========================================================================================
-- Stored Procedure: dbo.Rpt_proc_OFRReport
-- Description: Retrieves Operational Fund Requisition (OFR) report data including Master
--              Job Information and Detail Expense breakdown. Supports multi-job selection,
--              dynamic Organization (Company) & Branch resolution, and date/status filtering.
--              OPTIMIZED: Clustered primary key on #MasterRecords, static branch resolution,
--              and OPTION (RECOMPILE) for sub-second execution across records.
--              Aligned with Dashboard Overview calculations.
-- =========================================================================================
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE [dbo].[Rpt_proc_OFRReport]
    @CompanyCode          VARCHAR(50)   = NULL,
    @BranchCode           NVARCHAR(MAX) = NULL,   -- Comma-delimited list of multiple Branch Codes
    @FromDate             DATETIME      = NULL,
    @ToDate               DATETIME      = NULL,
    @ShipmentModeId       VARCHAR(500)  = NULL,
    @CustomerId           VARCHAR(500)  = NULL,
    @JobNo                NVARCHAR(MAX) = NULL,   -- Comma-delimited list of multiple Job Nos (e.g. 'JOB-01,JOB-02')
    @ServiceProvidedById  VARCHAR(500)  = NULL,
    @OFRReportType        VARCHAR(100)  = NULL,
    @SelectedOfrNos       NVARCHAR(MAX) = NULL
AS
BEGIN
    SET NOCOUNT ON;

    -- 1. Parse Multi-Select Parameters into Indexed Temp Tables
    CREATE TABLE #SelectedOfrs (OFRNo NVARCHAR(100) COLLATE DATABASE_DEFAULT PRIMARY KEY);
    IF @SelectedOfrNos IS NOT NULL AND LTRIM(RTRIM(@SelectedOfrNos)) <> ''
    BEGIN
        INSERT INTO #SelectedOfrs (OFRNo)
        SELECT DISTINCT LTRIM(RTRIM(value))
        FROM STRING_SPLIT(@SelectedOfrNos, ',')
        WHERE LTRIM(RTRIM(value)) <> '';
    END

    CREATE TABLE #SelectedJobs (JobNo NVARCHAR(100) COLLATE DATABASE_DEFAULT PRIMARY KEY);
    IF @JobNo IS NOT NULL AND LTRIM(RTRIM(@JobNo)) <> ''
    BEGIN
        INSERT INTO #SelectedJobs (JobNo)
        SELECT DISTINCT LTRIM(RTRIM(value))
        FROM STRING_SPLIT(@JobNo, ',')
        WHERE LTRIM(RTRIM(value)) <> '';
    END

    CREATE TABLE #SelectedCustomers (CustomerId NVARCHAR(100) COLLATE DATABASE_DEFAULT PRIMARY KEY);
    IF @CustomerId IS NOT NULL AND LTRIM(RTRIM(@CustomerId)) <> ''
    BEGIN
        INSERT INTO #SelectedCustomers (CustomerId)
        SELECT DISTINCT LTRIM(RTRIM(value))
        FROM STRING_SPLIT(@CustomerId, ',')
        WHERE LTRIM(RTRIM(value)) <> '';
    END

    CREATE TABLE #SelectedShipmentModes (ShipmentModeId NVARCHAR(100) COLLATE DATABASE_DEFAULT PRIMARY KEY);
    IF @ShipmentModeId IS NOT NULL AND LTRIM(RTRIM(@ShipmentModeId)) <> ''
    BEGIN
        INSERT INTO #SelectedShipmentModes (ShipmentModeId)
        SELECT DISTINCT LTRIM(RTRIM(value))
        FROM STRING_SPLIT(@ShipmentModeId, ',')
        WHERE LTRIM(RTRIM(value)) <> '';
    END

    CREATE TABLE #SelectedBranches (BranchCode NVARCHAR(100) COLLATE DATABASE_DEFAULT PRIMARY KEY);
    IF @BranchCode IS NOT NULL AND LTRIM(RTRIM(@BranchCode)) <> '' AND UPPER(LTRIM(RTRIM(@BranchCode))) <> 'ALL'
    BEGIN
        INSERT INTO #SelectedBranches (BranchCode)
        SELECT DISTINCT LTRIM(RTRIM(value))
        FROM STRING_SPLIT(@BranchCode, ',')
        WHERE LTRIM(RTRIM(value)) <> '';
    END

    CREATE TABLE #SelectedServiceTypes (ServiceTypeId NVARCHAR(100) COLLATE DATABASE_DEFAULT PRIMARY KEY);
    IF @ServiceProvidedById IS NOT NULL AND LTRIM(RTRIM(@ServiceProvidedById)) <> ''
    BEGIN
        INSERT INTO #SelectedServiceTypes (ServiceTypeId)
        SELECT DISTINCT LTRIM(RTRIM(value))
        FROM STRING_SPLIT(@ServiceProvidedById, ',')
        WHERE LTRIM(RTRIM(value)) <> '';
    END

    -- 2. Resolve Dynamic Organization (Company) and Branch once statically
    DECLARE @OrgName NVARCHAR(200) = 'Formosa Logistics Limited';
    DECLARE @OrgAddress NVARCHAR(500) = '21, Hazaribagh, Dhaka-1209';
    DECLARE @BranchName NVARCHAR(200) = '';

    SELECT TOP 1
        @OrgName = CompanyName,
        @OrgAddress = COALESCE(NULLIF(LTRIM(RTRIM(Address1)), ''), LTRIM(RTRIM(Address2)), @OrgAddress)
    FROM Core_Company
    WHERE (@CompanyCode IS NOT NULL AND @CompanyCode <> '' AND CompanyCode = @CompanyCode)
       OR (@CompanyCode IS NULL OR @CompanyCode = '')
    ORDER BY CASE WHEN @CompanyCode IS NOT NULL AND @CompanyCode <> '' AND CompanyCode = @CompanyCode THEN 0 ELSE 1 END;

    SELECT TOP 1
        @BranchName = BranchName,
        @OrgAddress = COALESCE(NULLIF(LTRIM(RTRIM(Address)), ''), @OrgAddress)
    FROM Core_Branch
    WHERE (@BranchCode IS NOT NULL AND @BranchCode <> '' AND UPPER(@BranchCode) <> 'ALL' AND BranchCode IN (SELECT BranchCode FROM #SelectedBranches))
       OR (@BranchCode IS NULL OR @BranchCode = '' OR UPPER(@BranchCode) = 'ALL')
    ORDER BY CASE WHEN @BranchCode IS NOT NULL AND @BranchCode <> '' AND UPPER(@BranchCode) <> 'ALL' AND BranchCode IN (SELECT BranchCode FROM #SelectedBranches) THEN 0 ELSE 1 END;

    -- Adjust ToDate to end of day
    DECLARE @ToDateEnd DATETIME = NULL;
    IF @ToDate IS NOT NULL
    BEGIN
        SET @ToDateEnd = DATEADD(SECOND, -1, DATEADD(DAY, 1, @ToDate));
    END

    -- 3. Retrieve Master OFR Data into #MasterRecords
    CREATE TABLE #MasterRecords (
        OFRNo NVARCHAR(50) NOT NULL,
        JobNo NVARCHAR(50) NOT NULL,
        CustomerId NVARCHAR(50),
        CustomerName NVARCHAR(200),
        Quantity NVARCHAR(50),
        InvoiceNo NVARCHAR(50),
        [Date] VARCHAR(10),
        LCValue VARCHAR(50),
        BLNo NVARCHAR(100),
        [Weight] NVARCHAR(50),
        ShipmentMode NVARCHAR(100),
        OrganizationName NVARCHAR(200),
        BranchName NVARCHAR(200),
        CompanyAddress NVARCHAR(500),
        OFRReportType VARCHAR(100),
        ApproveBy NVARCHAR(100),
        CustomUser NVARCHAR(100),
        [Status] VARCHAR(30),
        PrintDateTime VARCHAR(50),
        CONSTRAINT PK_MasterRecords PRIMARY KEY CLUSTERED (OFRNo, JobNo)
    );

    INSERT INTO #MasterRecords
    SELECT
        ofr.OFRNo,
        ofr.JobNo,
        COALESCE(doc.CustomerId, '') AS CustomerId,
        COALESCE(NULLIF(cust.CustomerName, ''), doc.CustomerId, '') AS CustomerName,
        CASE
            WHEN doc.Quntity1 IS NOT NULL THEN CONCAT(CONVERT(VARCHAR(50), doc.Quntity1), ' ', COALESCE(doc.Unit1, 'PKG'))
            ELSE '1.00 PKG'
        END AS Quantity,
        COALESCE(NULLIF(doc.InvoiceNo, ''), ofr.OFRNo, '') AS InvoiceNo,
        CONVERT(VARCHAR(10), COALESCE(ofr.OFRDate, doc.[Date], GETDATE()), 103) AS [Date],
        ISNULL(CONVERT(VARCHAR(50), doc.Lcvalue), '0.00') AS LCValue,
        COALESCE(NULLIF(doc.Hawb, ''), NULLIF(doc.Mawb, ''), NULLIF(doc.Beno, ''), NULLIF(doc.BillNo, ''), '') AS BLNo,
        CASE
            WHEN doc.Quntity2 IS NOT NULL THEN CONCAT(CONVERT(VARCHAR(50), doc.Quntity2), COALESCE(doc.Unit2, 'KG'))
            ELSE '36.00KG'
        END AS [Weight],
        COALESCE(expType.ExpenseType, 'Air Import') AS ShipmentMode,
        @OrgName AS OrganizationName,
        COALESCE(br.BranchName, @BranchName) AS BranchName,
        @OrgAddress AS CompanyAddress,
        COALESCE(@OFRReportType, 'Operational Fund Requisition') AS OFRReportType,
        COALESCE(ofr.ApprovedUser, ofr.BillAdjustApprovalUser, '') AS ApproveBy,
        COALESCE(ofr.ApprovedUser, ofr.BillAdjustApprovalUser, '') AS CustomUser,
        CASE
            WHEN ofr.BillAdjustApprovalUser IS NOT NULL OR ofr.BillAdjustApproveDate IS NOT NULL THEN 'Final'
            WHEN ofr.ApprovedUser IS NOT NULL OR ofr.ApprovedDate IS NOT NULL THEN 'Approved'
            ELSE 'Pending'
        END AS [Status],
        CONVERT(VARCHAR(30), GETDATE(), 103) + ' ' + RIGHT(CONVERT(VARCHAR(30), GETDATE(), 100), 7) AS PrintDateTime
    FROM CF_OperationalFundRequisitionEntry ofr WITH (NOLOCK)
    LEFT JOIN Sep_Documentation doc WITH (NOLOCK) ON ofr.JobNo = doc.JobNo
    LEFT JOIN Sales_Customer cust WITH (NOLOCK) ON doc.CustomerId = cust.CustomerId
    LEFT JOIN CF_Def_ExpenseType expType WITH (NOLOCK) ON doc.ExpenseTypeId = expType.ExpenseTypeId
    LEFT JOIN HRM_Employee emp WITH (NOLOCK) ON ISNULL(ofr.EmployeeID, doc.EmployeeID) = emp.EmployeeId
    LEFT JOIN Core_Branch br WITH (NOLOCK) ON emp.BranchCode = br.BranchCode
    WHERE (NOT EXISTS (SELECT 1 FROM #SelectedOfrs) OR ofr.OFRNo IN (SELECT OFRNo FROM #SelectedOfrs))
      AND (NOT EXISTS (SELECT 1 FROM #SelectedJobs) OR ofr.JobNo IN (SELECT JobNo FROM #SelectedJobs))
      AND (NOT EXISTS (SELECT 1 FROM #SelectedCustomers) OR doc.CustomerId IN (SELECT CustomerId FROM #SelectedCustomers))
      AND (NOT EXISTS (SELECT 1 FROM #SelectedShipmentModes)
           OR doc.ExpenseTypeId IN (SELECT ShipmentModeId FROM #SelectedShipmentModes)
           OR ofr.ExpenseTypeId IN (SELECT ShipmentModeId FROM #SelectedShipmentModes))
      AND (NOT EXISTS (SELECT 1 FROM #SelectedBranches) OR ISNULL(emp.BranchCode, '01') IN (SELECT BranchCode FROM #SelectedBranches))
      AND (@CompanyCode IS NULL OR @CompanyCode = '' OR ofr.CompanyCode = @CompanyCode OR doc.CompanyCode = @CompanyCode)
      AND (@FromDate IS NULL OR COALESCE(ofr.OFRDate, doc.[Date]) >= CAST(@FromDate AS DATE))
      AND (@ToDateEnd IS NULL OR COALESCE(ofr.OFRDate, doc.[Date]) <= @ToDateEnd)
      AND (
          @OFRReportType IS NULL OR @OFRReportType = ''
          OR (@OFRReportType = 'OFR Report')
          OR (@OFRReportType = 'OFR Approval Report' AND (ofr.ApprovedUser IS NOT NULL OR ofr.ApprovedDate IS NOT NULL OR ofr.BillAdjustApprovalUser IS NOT NULL OR ofr.BillAdjustApproveDate IS NOT NULL))
          OR (@OFRReportType = 'OFR Final Report' AND (ofr.BillAdjustApprovalUser IS NOT NULL OR ofr.BillAdjustApproveDate IS NOT NULL))
      )
    ORDER BY ofr.OFRDate DESC, ofr.TC DESC
    OPTION (RECOMPILE);

    -- Return 1st Result Set: Master Records
    SELECT * FROM #MasterRecords ORDER BY [Date] DESC, OFRNo DESC;

    -- PERF: lookups keyed as NVARCHAR so the join to OFR details (nvarchar) can hash/seek
    --       (varchar vs nvarchar implicit conversion caused millions of lookup reads)
    CREATE TABLE #Heads (ExpenseHeadId NVARCHAR(100) COLLATE DATABASE_DEFAULT PRIMARY KEY, ExpenseHead NVARCHAR(100), IsReceiptable NVARCHAR(100));
    INSERT #Heads SELECT ExpenseHeadID, ExpenseHead, IsReceiptable FROM CF_Def_ExpenseHead WITH (NOLOCK) WHERE ExpenseHeadID IS NOT NULL;
    CREATE TABLE #SvcTypes (ServiceTypeId NVARCHAR(100) COLLATE DATABASE_DEFAULT PRIMARY KEY, ServiceTypeName NVARCHAR(100));
    INSERT #SvcTypes SELECT ServiceTypeID, ServiceTypeName FROM Core_ServiceType WITH (NOLOCK) WHERE ServiceTypeID IS NOT NULL;

    -- Return 2nd Result Set: Detail Expense Records for the matched jobs
    SELECT
        det.TC,
        det.OFRNo,
        det.JobNo,
        det.ExpenseHeadId,
        COALESCE(head.ExpenseHead, det.ExpenseHeadId, 'Expense') AS ExpenseHead,
        ISNULL(det.EstimatedAmount, 0) AS RequisitionAmount,
        CASE
            WHEN m.[Status] IN ('Approved', 'Final') THEN ISNULL(det.ActualAmount, ISNULL(det.EstimatedAmount, 0))
            ELSE 0
        END AS ApprovalAmount,
        -- after Adjust Approval the confirmed amount is the final amount
        CASE WHEN EXISTS (SELECT 1 FROM CF_OperationalFundRequisitionEntry fin WITH (NOLOCK) WHERE fin.OFRNo = det.OFRNo AND fin.BillAdjustApprovalUser > '')
             THEN ISNULL(det.AdjustApprovalAmount, ISNULL(det.BillAdjustAmount, ISNULL(det.ActualAmount, 0)))
             ELSE ISNULL(det.BillAdjustAmount, ISNULL(det.ActualAmount, ISNULL(det.EstimatedAmount, 0)))
        END AS FinalAmount,
        CASE
            WHEN UPPER(LTRIM(RTRIM(COALESCE(head.IsReceiptable, '')))) IN ('Y', 'YES', '1', 'TRUE') THEN CAST(1 AS BIT)
            ELSE CAST(0 AS BIT)
        END AS IsReceiptable,
        det.ServiceTypeId,
        COALESCE(st.ServiceTypeName, 'Custom') AS ServiceTypeName,
        det.ExpenseHeadRemarks AS Remarks
    FROM CF_OperationalFundRequisitionDetails det WITH (NOLOCK)
    INNER JOIN #MasterRecords m ON det.JobNo = m.JobNo AND det.OFRNo = m.OFRNo
    LEFT JOIN #Heads head ON det.ExpenseHeadId = head.ExpenseHeadId
    LEFT JOIN #SvcTypes st ON det.ServiceTypeId = st.ServiceTypeId
    WHERE (NOT EXISTS (SELECT 1 FROM #SelectedServiceTypes)
           OR det.ServiceTypeId IN (SELECT ServiceTypeId FROM #SelectedServiceTypes)
           OR st.ServiceTypeName IN (SELECT ServiceTypeId FROM #SelectedServiceTypes))
    ORDER BY det.JobNo, det.TC
    OPTION (RECOMPILE);

    -- Cleanup
    DROP TABLE #MasterRecords;
    DROP TABLE #SelectedOfrs;
    DROP TABLE #SelectedJobs;
    DROP TABLE #SelectedCustomers;
    DROP TABLE #SelectedShipmentModes;
    DROP TABLE #SelectedBranches;
    DROP TABLE #SelectedServiceTypes;
END;
GO

/* =====================================================================================
   usp_OFR_CancelApproval
   Delete button of both approval interfaces. The requisition itself is never deleted:
     @Screen = 'APPROVAL'  removes the advance voucher, the requisition goes back to Waiting for approval
     @Screen = 'ADJUST'    removes the adjustment voucher, the job goes back to Waiting for approval
   Refused when the voucher is already approved in accounts, or when a later step exists.
   @OFRNos = one requisition, or several separated by commas. All of them or none.
   Business errors are raised with number 50010 so the UI can show the message.
   Safe to run multiple times.
   ===================================================================================== */
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE [dbo].[usp_OFR_CancelApproval]
    @Screen NVARCHAR(10),
    @OFRNos NVARCHAR(MAX)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @IsAdjust BIT = CASE WHEN @Screen = N'ADJUST' THEN 1 ELSE 0 END, @Err NVARCHAR(1000), @OFRNo NVARCHAR(50), @Res NVARCHAR(255), @LockRc INT, @Now DATETIME = GETDATE(), @Count INT;
    DECLARE @O TABLE (OFRNo NVARCHAR(50) PRIMARY KEY, JobNo NVARCHAR(50), VoucherCode NVARCHAR(50), VoucherNo NVARCHAR(50), IsApproved NVARCHAR(50), Blocker NVARCHAR(200));

    IF @Screen NOT IN (N'APPROVAL', N'ADJUST') THROW 50010, N'Unknown screen.', 1;

    INSERT INTO @O (OFRNo) SELECT DISTINCT LEFT(LTRIM(RTRIM(value)), 50) FROM STRING_SPLIT(@OFRNos, N',') WHERE LTRIM(RTRIM(value)) <> N'';
    SELECT @Count = COUNT(*) FROM @O;
    IF @Count = 0 THROW 50010, N'Select at least one requisition.', 1;

    BEGIN TRY
        BEGIN TRANSACTION;

        /* the same lock as usp_OFR_ApproveAndPost, always in the same order */
        SELECT @OFRNo = MIN(OFRNo) FROM @O;
        WHILE @OFRNo IS NOT NULL
        BEGIN
            SET @Res = N'OFR_POST_' + @OFRNo;
            EXEC @LockRc = sp_getapplock @Resource = @Res, @LockMode = 'Exclusive', @LockOwner = 'Transaction', @LockTimeout = 15000;
            IF @LockRc < 0 THROW 50010, N'Another user is saving one of these requisitions. Try again.', 1;
            SELECT @OFRNo = MIN(OFRNo) FROM @O WHERE OFRNo > @OFRNo;
        END

        UPDATE o SET o.JobNo = e.JobNo,
               o.Blocker = CASE
                   WHEN @IsAdjust = 0 AND NULLIF(e.ApprovedUser, N'') IS NULL THEN N'is not approved'
                   WHEN @IsAdjust = 1 AND NULLIF(e.BillAdjustApprovalUser, N'') IS NULL THEN N'has no adjust approval'
                   WHEN @IsAdjust = 0 AND NULLIF(e.BillAdjustApprovalUser, N'') IS NOT NULL THEN N'has an adjust approval. Delete that in Adjust Approval first'
                   WHEN @IsAdjust = 0 AND EXISTS (SELECT 1 FROM dbo.CF_OperationalFundRequisitionDetails d WHERE d.OFRNo = e.OFRNo AND d.AdjustUser > N'')
                        THEN N'already has actual expenses entered. Remove the bill adjust entry first' END
        FROM @O o INNER JOIN dbo.CF_OperationalFundRequisitionEntry e ON e.OFRNo = o.OFRNo;

        UPDATE o SET o.VoucherCode = v.VoucherEntryCodeNo, o.VoucherNo = v.VoucherNo, o.IsApproved = v.IsApproved
        FROM @O o CROSS APPLY dbo.fn_OFR_Voucher(o.JobNo, @IsAdjust) v;

        SELECT TOP (1) @Err = N'Requisition ' + OFRNo + CASE WHEN JobNo IS NULL THEN N' was not found.' ELSE N' ' + Blocker + N'.' END
        FROM @O WHERE JobNo IS NULL OR Blocker IS NOT NULL ORDER BY OFRNo;
        IF @Err IS NULL
            SELECT TOP (1) @Err = N'Voucher ' + VoucherNo + N' of ' + OFRNo + N' is already approved in accounts, so it cannot be deleted.'
            FROM @O WHERE IsApproved IN (N'Y', N'1', N'Approved', N'Posted') ORDER BY OFRNo;
        IF @Err IS NOT NULL THROW 50010, @Err, 1;

        DELETE d FROM dbo.Acc_VoucherEntryDetails d INNER JOIN @O o ON o.VoucherCode = d.VoucherEntryCodeNo;
        DELETE v FROM dbo.Acc_VoucherEntry v INNER JOIN @O o ON o.VoucherCode = v.VoucherEntryCodeNo;

        IF @IsAdjust = 0
        BEGIN
            UPDATE d SET d.ActualAmount = 0, d.ModifyDate = @Now
            FROM dbo.CF_OperationalFundRequisitionDetails d INNER JOIN @O o ON o.OFRNo = d.OFRNo;
            UPDATE e SET e.ApprovedUser = NULL, e.ApprovedDate = NULL, e.ApprovedModifyDate = NULL, e.CashBank = N'', e.BankAccount = N''
            FROM dbo.CF_OperationalFundRequisitionEntry e INNER JOIN @O o ON o.OFRNo = e.OFRNo;
        END
        ELSE
        BEGIN
            UPDATE d SET d.AdjustApprovalAmount = 0, d.DifferentAmount2 = 0, d.AdjustDetailsCashBank = N'', d.AdjustDetailsBankAccount = N'', d.ModifyDate = @Now
            FROM dbo.CF_OperationalFundRequisitionDetails d INNER JOIN @O o ON o.OFRNo = d.OFRNo;
            UPDATE e SET e.BillAdjustApprovalUser = NULL, e.BillAdjustApproveDate = NULL, e.BillAdjustApproveModifyDate = NULL, e.CashBank2 = N'', e.BankAccount2 = N''
            FROM dbo.CF_OperationalFundRequisitionEntry e INNER JOIN @O o ON o.OFRNo = e.OFRNo;
        END

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH

    SELECT CAST(1 AS BIT) AS Success,
           CONVERT(NVARCHAR(10), @Count) + CASE WHEN @Count = 1 THEN N' approval and its journal voucher' ELSE N' approvals and their journal vouchers' END
           + N' deleted. Find ' + CASE WHEN @Count = 1 THEN N'it' ELSE N'them' END + N' again under Waiting for approval.' AS Message;
END
GO
