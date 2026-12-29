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
