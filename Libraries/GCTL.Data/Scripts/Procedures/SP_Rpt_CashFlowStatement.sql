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
