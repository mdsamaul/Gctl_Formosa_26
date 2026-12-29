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
