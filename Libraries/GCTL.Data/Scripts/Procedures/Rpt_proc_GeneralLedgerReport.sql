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
