/* =====================================================================================
   Creates the Customer Advance head. The Chart of Accounts does not have it, and money received
   above the selected bills cannot be posted without it.
     203 Current Liabilities > 203010 Customer Advance > 20301000001 Customer Advance
   Each customer's own ledger is opened under it on the first advance.
   Needs the approval of the accounts department before it is run. Safe to run multiple times.
   ===================================================================================== */
SET XACT_ABORT ON;
GO
IF NOT EXISTS (SELECT 1 FROM dbo.Acc_ControlLedger WHERE ControlLedgerCodeNo = N'203')
    THROW 50000, 'Control ledger 203 (Current Liabilities) is not found. Nothing was created.', 1;

IF EXISTS (SELECT 1 FROM dbo.Acc_SubControlLedger WHERE SubControlLedgerCodeNo = N'203010' AND SubControlLedgerName NOT LIKE N'%Advance%')
    THROW 50000, 'Sub-control code 203010 is already used by another head. Nothing was created.', 1;

BEGIN TRANSACTION;

IF NOT EXISTS (SELECT 1 FROM dbo.Acc_SubControlLedger WHERE SubControlLedgerCodeNo = N'203010')
    INSERT INTO dbo.Acc_SubControlLedger (GroupLedgerCodeNo, ControlLedgerCodeNo, SubControlLedgerCodeNo, SubControlLedgerName, ShortName, IsActive, LUser, LDate)
    SELECT TOP (1) GroupLedgerCodeNo, N'203', N'203010', N'Customer Advance', N'CUST-ADV', 'Y', N'System', GETDATE() FROM dbo.Acc_ControlLedger WHERE ControlLedgerCodeNo = N'203';

IF NOT EXISTS (SELECT 1 FROM dbo.Acc_SubsidiaryLedger WHERE SubsidiaryLedgerCodeNo = N'20301000001')
    INSERT INTO dbo.Acc_SubsidiaryLedger (GroupLedgerCodeNo, ControlLedgerCodeNo, SubControlLedgerCodeNo, SubsidiaryLedgerCodeNo, SusidiaryLedgerCodeNo, SubsidiaryLedgerName, ShortName, IsActive, LUser, LDate)
    SELECT TOP (1) GroupLedgerCodeNo, N'203', N'203010', N'20301000001', N'20301000001', N'Customer Advance', N'CUST-ADV', 'Y', N'System', GETDATE() FROM dbo.Acc_ControlLedger WHERE ControlLedgerCodeNo = N'203';

COMMIT TRANSACTION;

SELECT SubsidiaryLedgerCodeNo, SubsidiaryLedgerName FROM dbo.Acc_SubsidiaryLedger WHERE SubsidiaryLedgerCodeNo = N'20301000001';
GO
