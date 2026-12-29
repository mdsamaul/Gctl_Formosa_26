/* =====================================================================================
   Indexes for Bill Entry, Payment Receive and the accounts reports.
   Each one is created only if it is missing. The database already has good indexes on bills, jobs and
   voucher dates; only the gaps are filled. Run outside office hours: building an index on a big table
   locks it while it runs. On Enterprise edition you can add ONLINE = ON.
   ===================================================================================== */
SET ANSI_NULLS ON; SET QUOTED_IDENTIFIER ON; SET ANSI_PADDING ON; SET ANSI_WARNINGS ON;
SET ARITHABORT ON; SET CONCAT_NULL_YIELDS_NULL ON; SET NUMERIC_ROUNDABORT OFF;
GO
/* Voucher of a payment receipt (Reference = Payment Receive No.): grid, JV view, report, edit. */
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_Acc_VoucherEntry_Reference' AND object_id = OBJECT_ID(N'dbo.Acc_VoucherEntry'))
    CREATE NONCLUSTERED INDEX IX_Acc_VoucherEntry_Reference ON dbo.Acc_VoucherEntry (Reference, VoucherType_Code)
    INCLUDE (VoucherEntryCodeNo, VoucherNo, VoucherDate, IsApproved, IsActive);
GO
/* Payment by number: open, edit, delete, report. */
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_PaymentReceive_PaymentReceiveID' AND object_id = OBJECT_ID(N'dbo.PaymentReceive'))
    CREATE NONCLUSTERED INDEX IX_PaymentReceive_PaymentReceiveID ON dbo.PaymentReceive (PaymentReceiveID)
    INCLUDE (CustomerID, Amount, PaymentReceiveDate, PaymentModeCode);
GO
/* Next money receipt number. */
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_PaymentReceive_MRNo' AND object_id = OBJECT_ID(N'dbo.PaymentReceive'))
    CREATE NONCLUSTERED INDEX IX_PaymentReceive_MRNo ON dbo.PaymentReceive (MRNo);
GO
/* Received amount of a bill, leaving out the payment being edited. Covers due lists, grids and reports. */
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_PaymentReceiveDetails_Invoice_Payment' AND object_id = OBJECT_ID(N'dbo.PaymentReceiveDetails'))
    CREATE NONCLUSTERED INDEX IX_PaymentReceiveDetails_Invoice_Payment ON dbo.PaymentReceiveDetails (InvoiceNo, PaymentReceiveID)
    INCLUDE (Amount);
GO
/* Due and total sales per customer. */
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_CF_BillEntry_Customer_Due' AND object_id = OBJECT_ID(N'dbo.CF_BillEntry'))
    CREATE NONCLUSTERED INDEX IX_CF_BillEntry_Customer_Due ON dbo.CF_BillEntry (CustomerID, BillDate)
    INCLUDE (BillNo, BillAmount, SpecialDiscount);
GO
/* Links between receipt vouchers and bills. */
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_Acc_VoucherInvoicePaymentReceived_VoucherNo' AND object_id = OBJECT_ID(N'dbo.Acc_VoucherInvoicePaymentReceived'))
    CREATE NONCLUSTERED INDEX IX_Acc_VoucherInvoicePaymentReceived_VoucherNo ON dbo.Acc_VoucherInvoicePaymentReceived (VoucherNo)
    INCLUDE (InvoiceNo, Amount);
GO
/* Voucher lines by account: General Ledger of one account over a long period. */
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_Acc_VoucherEntryDetails_Acc_Voucher' AND object_id = OBJECT_ID(N'dbo.Acc_VoucherEntryDetails'))
    CREATE NONCLUSTERED INDEX IX_Acc_VoucherEntryDetails_Acc_Voucher ON dbo.Acc_VoucherEntryDetails (AccCode, VoucherEntryCodeNo)
    INCLUDE (DebitAmount, CreditAmount, IsActive);
GO
/* Voucher lines by voucher: Trial Balance and all statements read this index only. */
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_Acc_VoucherEntryDetails_Voucher_Acc' AND object_id = OBJECT_ID(N'dbo.Acc_VoucherEntryDetails'))
    CREATE NONCLUSTERED INDEX IX_Acc_VoucherEntryDetails_Voucher_Acc ON dbo.Acc_VoucherEntryDetails (VoucherEntryCodeNo, AccCode)
    INCLUDE (DebitAmount, CreditAmount, IsActive);
GO
