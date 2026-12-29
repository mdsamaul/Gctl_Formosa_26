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
