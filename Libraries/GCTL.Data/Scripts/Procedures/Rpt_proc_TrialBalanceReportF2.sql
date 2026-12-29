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
