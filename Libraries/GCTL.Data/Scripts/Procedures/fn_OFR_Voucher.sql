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
