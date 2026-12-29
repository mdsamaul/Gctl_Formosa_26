/* Read-only checks for Bill Entry, Payment Receive and the accounts reports. Nothing is changed. */

/* 1. Shipment modes whose bills cannot be posted: no revenue ledger, or the ledger does not exist. */
SELECT t.ExpenseTypeID, t.ExpenseType, t.RevenueLedgerCodeNo
FROM dbo.CF_Def_ExpenseType t
WHERE NOT EXISTS (SELECT 1 FROM dbo.vw_Acc_Account a WHERE a.GroupCode LIKE N'4%' AND (a.AccCode = t.RevenueLedgerCodeNo OR a.SubSubCode = t.RevenueLedgerCodeNo));

/* 2. Customers with jobs or bills but no Trade Receivable ledger. */
SELECT c.CustomerID, c.CustomerName
FROM dbo.Sales_Customer c
WHERE EXISTS (SELECT 1 FROM dbo.Sep_Documentation d WHERE d.CustomerID = c.CustomerID)
  AND NOT EXISTS (SELECT 1 FROM dbo.vw_Acc_Account a WHERE a.SubSubCode = N'10200100001' AND (a.KeyId = c.CustomerID OR a.AccName = c.CustomerName));

/* 3. Bills without a sales voucher. Open the bill and save it again to post it. */
SELECT b.BillNo, b.BillDate, b.CustomerID, b.BillAmount
FROM dbo.CF_BillEntry b OUTER APPLY dbo.fn_Acc_SourceVoucher(N'BILL', b.BillNo) v
WHERE v.VoucherNo IS NULL AND b.BillAmount > 0 ORDER BY b.BillDate DESC;

/* 4. Sales vouchers posted to a different customer than the bill. The old program used the first customer
      in the chart when a customer had no ledger. */
SELECT b.BillNo, b.CustomerID AS BillCustomer, v.VoucherNo, d.AccCode, a.AccName AS PostedTo, d.DebitAmount
FROM dbo.CF_BillEntry b
CROSS APPLY dbo.fn_Acc_SourceVoucher(N'BILL', b.BillNo) v
INNER JOIN dbo.Acc_VoucherEntryDetails d ON d.VoucherEntryCodeNo = v.VoucherEntryCodeNo AND d.AccCode LIKE N'10200100001%'
INNER JOIN dbo.vw_Acc_Account a ON a.AccCode = d.AccCode
LEFT JOIN dbo.Sales_Customer c ON c.CustomerID = b.CustomerID
WHERE a.KeyId <> b.CustomerID AND a.AccName <> c.CustomerName;

/* 5. Sales vouchers with another amount than the bill (bills edited in the old program). */
SELECT b.BillNo, ISNULL(b.BillAmount, 0) - ISNULL(b.SpecialDiscount, 0) AS NetBill, v.VoucherNo, v.Status, s.Receivable
FROM dbo.CF_BillEntry b
CROSS APPLY dbo.fn_Acc_SourceVoucher(N'BILL', b.BillNo) v
CROSS APPLY (SELECT SUM(d.DebitAmount) AS Receivable FROM dbo.Acc_VoucherEntryDetails d WHERE d.VoucherEntryCodeNo = v.VoucherEntryCodeNo AND d.AccCode LIKE N'10200100001%') s
WHERE s.Receivable <> ISNULL(b.BillAmount, 0) - ISNULL(b.SpecialDiscount, 0);

/* 6. Payments without a receipt voucher (the old program lost it when several bill numbers were too long). */
SELECT p.PaymentReceiveID, p.PaymentReceiveDate, p.CustomerID, p.Amount
FROM dbo.PaymentReceive p OUTER APPLY dbo.fn_Acc_SourceVoucher(N'PAYMENT', p.PaymentReceiveID) v WHERE v.VoucherNo IS NULL;

/* 7. Unbalanced posted vouchers. These make the 'Difference' shown on the Balance Sheet. */
SELECT v.VoucherNo, v.VoucherDate, SUM(d.DebitAmount) AS Debit, SUM(d.CreditAmount) AS Credit
FROM dbo.fn_Acc_PostedVoucher(N'', N'') v INNER JOIN dbo.Acc_VoucherEntryDetails d ON d.VoucherEntryCodeNo = v.VoucherEntryCodeNo
GROUP BY v.VoucherNo, v.VoucherDate HAVING SUM(d.DebitAmount) <> SUM(d.CreditAmount);

/* 8. Opening balances: debit and credit must be equal. */
SELECT SUM(CASE WHEN TrType LIKE N'D%' THEN OpeningBalance ELSE 0 END) AS OpeningDebit, SUM(CASE WHEN TrType LIKE N'C%' THEN OpeningBalance ELSE 0 END) AS OpeningCredit
FROM dbo.Acc_Company_Opening_Balance WHERE DeletedAt IS NULL;
