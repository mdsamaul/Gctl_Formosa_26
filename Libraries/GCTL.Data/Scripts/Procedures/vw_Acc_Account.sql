/* vw_Acc_Account
   Chart of Accounts with readable names, one row per ledger account.
   A ledger can be stored as a customer ID, bank account number or expense head ID;
   this view shows "Name (ID)". TOP (1) lookups: a duplicate master row can never double an amount. */
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER VIEW [dbo].[vw_Acc_Account]
AS
SELECT g.GeneralLedgerCodeNo AS AccCode,
       CAST(COALESCE(CASE WHEN g.SubsidiaryLedgerCodeNo = N'20301000001' THEN N'Customer Advance - ' ELSE N'' END + LEFT(c.CustomerName, 180) + N' (' + c.CustomerID + N')',
                     b.AccountName + N' (' + b.AccountNO + N')',
                     e.ExpenseHead + N' (' + e.ExpenseHeadID + N')',
                     s.SupplierName + N' (' + s.SupplierId + N')',
                     NULLIF(LTRIM(RTRIM(g.GeneralLedgerName)), N''), g.GeneralLedgerCodeNo) AS NVARCHAR(320)) AS AccName,
       k.KeyId,
       g.GroupLedgerCodeNo AS GroupCode, ISNULL(gr.GroupLedgerName, N'Group ' + g.GroupLedgerCodeNo) AS GroupName,
       g.ControlLedgerCodeNo AS ControlCode, ISNULL(ct.ControlLedgerName, N'Control ' + g.ControlLedgerCodeNo) AS ControlName,
       g.SubControlLedgerCodeNo AS SubCode, ISNULL(sc.SubControlLedgerName, N'Sub-Control ' + g.SubControlLedgerCodeNo) AS SubName,
       g.SubsidiaryLedgerCodeNo AS SubSubCode, ISNULL(ss.SubsidiaryLedgerName, N'Subsidiary ' + g.SubsidiaryLedgerCodeNo) AS SubSubName,
       g.IsActive
FROM dbo.Acc_GeneralLedger g
CROSS APPLY (SELECT CASE WHEN g.GeneralLedgerName LIKE N'%(%)'
                         THEN SUBSTRING(g.GeneralLedgerName, LEN(g.GeneralLedgerName) - CHARINDEX(N'(', REVERSE(g.GeneralLedgerName)) + 2, CHARINDEX(N'(', REVERSE(g.GeneralLedgerName)) - 2)
                         ELSE LTRIM(RTRIM(g.GeneralLedgerName)) END AS KeyId) k
OUTER APPLY (SELECT TOP (1) i.CustomerID, i.CustomerName FROM dbo.Sales_Customer i WHERE i.CustomerID = k.KeyId AND NULLIF(i.CustomerName, N'') IS NOT NULL) c
OUTER APPLY (SELECT TOP (1) i.AccountName, i.AccountNO FROM dbo.Core_BankAccountInformation i WHERE i.AccountNO = k.KeyId AND g.SubControlLedgerCodeNo = N'102004' ORDER BY i.autoId) b
OUTER APPLY (SELECT TOP (1) i.ExpenseHead, i.ExpenseHeadID FROM dbo.CF_Def_ExpenseHead i WHERE i.ExpenseHeadID = k.KeyId AND g.GroupLedgerCodeNo LIKE N'3%' ORDER BY i.TC) e
OUTER APPLY (SELECT TOP (1) i.SupplierName, i.SupplierId FROM dbo.Sales_Def_Supplier i WHERE i.SupplierId = k.KeyId AND g.GroupLedgerCodeNo LIKE N'2%' ORDER BY i.TC) s
LEFT JOIN dbo.Acc_GroupLedger gr ON gr.GroupLedgerCodeNo = g.GroupLedgerCodeNo
LEFT JOIN dbo.Acc_ControlLedger ct ON ct.ControlLedgerCodeNo = g.ControlLedgerCodeNo
LEFT JOIN dbo.Acc_SubControlLedger sc ON sc.SubControlLedgerCodeNo = g.SubControlLedgerCodeNo
LEFT JOIN dbo.Acc_SubsidiaryLedger ss ON ss.SubsidiaryLedgerCodeNo = g.SubsidiaryLedgerCodeNo;
GO
