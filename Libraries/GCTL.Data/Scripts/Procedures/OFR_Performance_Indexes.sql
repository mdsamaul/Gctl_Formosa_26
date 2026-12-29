/* =====================================================================================
   Indexes for the Operational Fund approval interfaces, vouchers and reports.
   Each one is created only if it is missing. Run outside office hours: building an index
   on a big table locks it while it runs. On Enterprise edition you can add ONLINE = ON.
   ===================================================================================== */
SET ANSI_NULLS ON; SET QUOTED_IDENTIFIER ON; SET ANSI_PADDING ON; SET ANSI_WARNINGS ON;
SET ARITHABORT ON; SET CONCAT_NULL_YIELDS_NULL ON; SET NUMERIC_ROUNDABORT OFF;
GO
/* Requisition by number: open, save, print. There was no index on OFRNo before. */
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_CF_OFREntry_OFRNo' AND object_id = OBJECT_ID(N'dbo.CF_OperationalFundRequisitionEntry'))
    CREATE NONCLUSTERED INDEX IX_CF_OFREntry_OFRNo ON dbo.CF_OperationalFundRequisitionEntry (OFRNo)
    INCLUDE (JobNo, OFRDate, ExpenseTypeID, EmployeeID, ApprovedUser, BillAdjustApprovalUser);
GO
/* Pending / approved lists of the Approval screen. The Adjust screen already has IX_CF_OFREntry_BillAdjustApprovalUser. */
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_CF_OFREntry_ApprovedUser' AND object_id = OBJECT_ID(N'dbo.CF_OperationalFundRequisitionEntry'))
    CREATE NONCLUSTERED INDEX IX_CF_OFREntry_ApprovedUser ON dbo.CF_OperationalFundRequisitionEntry (ApprovedUser)
    INCLUDE (JobNo, OFRNo, OFRDate, ExpenseTypeID, BillAdjustApprovalUser);
GO
/* The voucher of a job: bottom grid, JV view, report, posting. */
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_Acc_VoucherEntry_InvoiceNo_Period' AND object_id = OBJECT_ID(N'dbo.Acc_VoucherEntry'))
    CREATE NONCLUSTERED INDEX IX_Acc_VoucherEntry_InvoiceNo_Period ON dbo.Acc_VoucherEntry (InvoiceNo, PeriodCodeNo)
    INCLUDE (VoucherEntryCodeNo, VoucherNo, VoucherDate, IsApproved, IsActive);
GO
/* Account lists and account lookup by name. Expense heads and banks are stored by ID or account number in GeneralLedgerName. */
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_Acc_GeneralLedger_Subsidiary_Name' AND object_id = OBJECT_ID(N'dbo.Acc_GeneralLedger'))
    CREATE NONCLUSTERED INDEX IX_Acc_GeneralLedger_Subsidiary_Name ON dbo.Acc_GeneralLedger (SubsidiaryLedgerCodeNo, GeneralLedgerName)
    INCLUDE (IsActive);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_Acc_GeneralLedger_Name' AND object_id = OBJECT_ID(N'dbo.Acc_GeneralLedger'))
    CREATE NONCLUSTERED INDEX IX_Acc_GeneralLedger_Name ON dbo.Acc_GeneralLedger (GeneralLedgerName)
    INCLUDE (SubsidiaryLedgerCodeNo, IsActive);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_Core_BankAccountInformation_AccountNO' AND object_id = OBJECT_ID(N'dbo.Core_BankAccountInformation'))
    CREATE NONCLUSTERED INDEX IX_Core_BankAccountInformation_AccountNO ON dbo.Core_BankAccountInformation (AccountNO)
    INCLUDE (AccountName);
GO
