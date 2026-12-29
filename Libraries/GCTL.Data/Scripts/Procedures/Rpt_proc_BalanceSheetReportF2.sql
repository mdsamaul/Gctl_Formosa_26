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
