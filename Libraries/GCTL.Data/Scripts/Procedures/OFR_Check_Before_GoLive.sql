/* Read-only checks. Nothing is changed. Run after installing the procedures. */

/* 1. Shipment modes without an advance ledger or expense ledger: these cannot be approved. */
SELECT t.ExpenseTypeID, t.ExpenseType, t.AdvanceLedgerCode, g.GeneralLedgerName AS AdvanceLedger, t.ExpenseLedgerCodeNo, s.SubsidiaryLedgerName AS ExpenseLedger
FROM dbo.CF_Def_ExpenseType t
LEFT JOIN dbo.Acc_GeneralLedger g ON g.GeneralLedgerCodeNo = t.AdvanceLedgerCode
LEFT JOIN dbo.Acc_SubsidiaryLedger s ON s.SubsidiaryLedgerCodeNo = t.ExpenseLedgerCodeNo
WHERE g.GeneralLedgerCodeNo IS NULL OR s.SubsidiaryLedgerCodeNo IS NULL;

/* 2. Expense heads in use without a ledger: their adjustment cannot be posted. */
SELECT DISTINCT d.ExpenseHeadID, h.ExpenseHead
FROM dbo.CF_OperationalFundRequisitionDetails d
LEFT JOIN dbo.CF_Def_ExpenseHead h ON h.ExpenseHeadID = d.ExpenseHeadID
WHERE NOT EXISTS (SELECT 1 FROM dbo.Acc_GeneralLedger g WHERE g.GeneralLedgerName = d.ExpenseHeadID);

/* 3. Advance vouchers that debited a customer (Trade Receivable) instead of Advance Against C&F Expense. */
SELECT v.VoucherNo, v.VoucherDate, v.InvoiceNo AS JobNo, x.AccCode, x.Description, x.DebitAmount
FROM dbo.Acc_VoucherEntry v
INNER JOIN dbo.Acc_VoucherEntryDetails x ON x.VoucherEntryCodeNo = v.VoucherEntryCodeNo
WHERE v.PeriodCodeNo IN (N'Requisition Approval', N'Requisition Entry', N'Requisition')
  AND x.DebitAmount > 0 AND x.AccCode LIKE N'10200100001%'
ORDER BY v.VoucherDate;

/* 4. Bank accounts used on requisitions that have no bank ledger. */
SELECT DISTINCT a.Acc
FROM dbo.CF_OperationalFundRequisitionDetails d
CROSS APPLY (VALUES (d.DetailsCashBank, d.DetailsBankAccount), (d.AdjustDetailsCashBank, d.AdjustDetailsBankAccount)) a (Src, Acc)
WHERE a.Src = N'Bank' AND NOT EXISTS (SELECT 1 FROM dbo.Acc_GeneralLedger g WHERE g.SubsidiaryLedgerCodeNo = N'10200400003' AND g.GeneralLedgerName = a.Acc);
