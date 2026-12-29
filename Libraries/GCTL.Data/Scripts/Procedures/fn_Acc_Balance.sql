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
