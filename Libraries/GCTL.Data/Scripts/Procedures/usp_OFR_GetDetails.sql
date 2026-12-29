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
