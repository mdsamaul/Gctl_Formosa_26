/* =====================================================================================
   Rpt_proc_VoucherReport
   One report procedure for Bill Entry and Payment Receive.
     @ReportType = 'VOUCHER'  voucher(s): JV view and printable Voucher Report
                   'LEDGER'   bill ledger: the bill, every payment against it and the balance
     @Source     = 'BILL' (bill numbers) or 'PAYMENT' (payment receive numbers)
     @KeysJson   = ["no","no"]
   Result set 1: company   2: vouchers   3: voucher lines or ledger lines
   Safe to run multiple times.
   ===================================================================================== */
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE [dbo].[Rpt_proc_VoucherReport]
    @ReportType NVARCHAR(10) = N'VOUCHER',
    @Source     NVARCHAR(10),
    @KeysJson   NVARCHAR(MAX)
AS
BEGIN
    SET NOCOUNT ON;

    CREATE TABLE #V (KeyNo NVARCHAR(50) COLLATE DATABASE_DEFAULT PRIMARY KEY, VoucherEntryCodeNo NVARCHAR(50) COLLATE DATABASE_DEFAULT, VoucherNo NVARCHAR(50) COLLATE DATABASE_DEFAULT, VoucherDate DATETIME,
                     Narration NVARCHAR(MAX) COLLATE DATABASE_DEFAULT, Status NVARCHAR(20) COLLATE DATABASE_DEFAULT, ApprovedBy NVARCHAR(50) COLLATE DATABASE_DEFAULT, LUser NVARCHAR(100) COLLATE DATABASE_DEFAULT,
                     CompanyCode NVARCHAR(50) COLLATE DATABASE_DEFAULT, TypeCode NVARCHAR(50) COLLATE DATABASE_DEFAULT, JobNo NVARCHAR(50) COLLATE DATABASE_DEFAULT, CustomerID NVARCHAR(50) COLLATE DATABASE_DEFAULT,
                     Mode NVARCHAR(100) COLLATE DATABASE_DEFAULT);
    INSERT INTO #V
    SELECT i.KeyNo, v.VoucherEntryCodeNo, v.VoucherNo, v.VoucherDate, v.Narration, v.Status, v.ApprovedBy, LTRIM(RTRIM(v.LUser)), COALESCE(NULLIF(v.Main_CompanyCode, N''), v.CompanyCode), v.VoucherType_Code,
           b.JobNo, COALESCE(b.CustomerID, p.CustomerID), COALESCE(t.ExpenseType, m.PaymentModeName)
    FROM (SELECT DISTINCT LEFT(LTRIM(RTRIM([value])), 50) AS KeyNo FROM OPENJSON(@KeysJson) WHERE LTRIM(RTRIM([value])) <> N'') i
    CROSS APPLY dbo.fn_Acc_SourceVoucher(@Source, i.KeyNo) v
    OUTER APPLY (SELECT TOP (1) x.JobNo, x.CustomerID, x.ExpenseTypeID FROM dbo.CF_BillEntry x WHERE @Source = N'BILL' AND x.BillNo = i.KeyNo) b
    OUTER APPLY (SELECT TOP (1) x.CustomerID, x.PaymentModeCode FROM dbo.PaymentReceive x WHERE @Source = N'PAYMENT' AND x.PaymentReceiveID = i.KeyNo) p
    OUTER APPLY (SELECT TOP (1) x.ExpenseType FROM dbo.CF_Def_ExpenseType x WHERE x.ExpenseTypeID = b.ExpenseTypeID) t
    OUTER APPLY (SELECT TOP (1) x.PaymentModeName FROM dbo.Sales_Def_PaymentMode x WHERE x.PaymentModeID = p.PaymentModeCode) m;

    /* 1. company */
    SELECT TOP (1) c.CompanyName, c.Address1 AS Address, c.Phone1 AS Phone, c.Email
    FROM dbo.Core_Company c ORDER BY CASE WHEN c.CompanyCode = (SELECT TOP (1) CompanyCode FROM #V) THEN 0 ELSE 1 END, c.CompanyCode;

    /* 2. vouchers */
    SELECT v.VoucherEntryCodeNo, v.VoucherNo, v.VoucherDate, v.Narration, v.KeyNo AS ReferenceNo, v.JobNo, c.CustomerName, v.Mode AS ShipmentMode,
           CASE v.TypeCode WHEN N'1' THEN N'Bank Receipt Voucher' WHEN N'3' THEN N'Cash Receipt Voucher' ELSE N'Journal Voucher' END AS VoucherTypeName,
           CASE WHEN v.Status = N'Approved' THEN N'Approved' ELSE N'Pending approval' END AS Status,
           COALESCE(NULLIF(LTRIM(RTRIM(ISNULL(p.FirstName, N'') + N' ' + ISNULL(p.LastName, N''))), N''), v.LUser) AS PreparedBy,
           CASE WHEN v.Status = N'Approved' THEN COALESCE(NULLIF(LTRIM(RTRIM(ISNULL(a.FirstName, N'') + N' ' + ISNULL(a.LastName, N''))), N''), v.ApprovedBy) END AS ApprovedByName,
           s.TotalDebit, s.TotalCredit
    FROM #V v
    OUTER APPLY (SELECT TOP (1) i.CustomerName FROM dbo.Sales_Customer i WHERE i.CustomerID = v.CustomerID) c
    OUTER APPLY (SELECT TOP (1) i.FirstName, i.LastName FROM dbo.Core_UserInfo i WHERE i.username = v.LUser) p
    OUTER APPLY (SELECT TOP (1) i.FirstName, i.LastName FROM dbo.Core_UserInfo i WHERE i.username = v.ApprovedBy) a
    OUTER APPLY (SELECT SUM(i.DebitAmount) AS TotalDebit, SUM(i.CreditAmount) AS TotalCredit FROM dbo.Acc_VoucherEntryDetails i WHERE i.VoucherEntryCodeNo = v.VoucherEntryCodeNo) s
    ORDER BY v.VoucherDate, v.VoucherNo;

    /* 3a. voucher lines */
    IF @ReportType = N'VOUCHER'
        SELECT v.VoucherEntryCodeNo, ROW_NUMBER() OVER (PARTITION BY v.VoucherEntryCodeNo ORDER BY CASE WHEN x.DebitAmount > 0 THEN 0 ELSE 1 END, x.autoId) AS SN, x.AccCode, COALESCE(NULLIF(x.Description, N''), g.AccName) AS AccName,
               ISNULL(x.DebitAmount, 0) AS Debit, ISNULL(x.CreditAmount, 0) AS Credit
        FROM #V v
        INNER JOIN dbo.Acc_VoucherEntryDetails x ON x.VoucherEntryCodeNo = v.VoucherEntryCodeNo
        LEFT JOIN dbo.vw_Acc_Account g ON g.AccCode = x.AccCode
        ORDER BY v.VoucherEntryCodeNo, CASE WHEN x.DebitAmount > 0 THEN 0 ELSE 1 END, x.autoId;     -- debit entries first

    /* 3b. bill ledger, grouped by bill; an advance is its own group */
    ELSE
    BEGIN
        DECLARE @Bill TABLE (BillNo NVARCHAR(50) PRIMARY KEY);
        IF @Source = N'BILL' INSERT INTO @Bill SELECT KeyNo FROM #V;
        ELSE INSERT INTO @Bill SELECT DISTINCT d.InvoiceNo FROM #V v INNER JOIN dbo.PaymentReceiveDetails d ON d.PaymentReceiveID = v.KeyNo;

        SELECT q.AccCode, q.AccName, q.VoucherDate, q.VoucherNo, q.Narration, q.CounterHead, q.Debit, q.Credit,
               SUM(q.Debit - q.Credit) OVER (PARTITION BY q.AccCode ORDER BY q.Ord, q.VoucherDate, q.Id ROWS UNBOUNDED PRECEDING) AS Balance
        FROM (
            SELECT b.BillNo AS AccCode, CAST(N'Trade Receivable' AS NVARCHAR(100)) AS AccName, b.BillDate AS VoucherDate, v.VoucherNo, v.Narration, CAST(N'C&F Revenue' AS NVARCHAR(200)) AS CounterHead,
                   ISNULL(b.BillAmount, 0) - ISNULL(b.SpecialDiscount, 0) AS Debit, CAST(0 AS DECIMAL(18,2)) AS Credit, 0 AS Ord, b.TC AS Id
            FROM @Bill i INNER JOIN dbo.CF_BillEntry b ON b.BillNo = i.BillNo
            OUTER APPLY dbo.fn_Acc_SourceVoucher(N'BILL', b.BillNo) v
            UNION ALL
            SELECT d.InvoiceNo, N'Trade Receivable', p.PaymentReceiveDate, v.VoucherNo, v.Narration, N'Payment ' + p.PaymentReceiveID, 0, d.Amount, 1, p.AutoID
            FROM @Bill i INNER JOIN dbo.PaymentReceiveDetails d ON d.InvoiceNo = i.BillNo
            INNER JOIN dbo.PaymentReceive p ON p.PaymentReceiveID = d.PaymentReceiveID
            OUTER APPLY dbo.fn_Acc_SourceVoucher(N'PAYMENT', p.PaymentReceiveID) v
            UNION ALL
            SELECT v.KeyNo, N'Customer Advance', p.PaymentReceiveDate, v.VoucherNo, v.Narration, m.PaymentModeName, 0, p.Amount - ISNULL(u.Used, 0), 2, p.AutoID
            FROM #V v INNER JOIN dbo.PaymentReceive p ON p.PaymentReceiveID = v.KeyNo AND @Source = N'PAYMENT'
            OUTER APPLY (SELECT SUM(d.Amount) AS Used FROM dbo.PaymentReceiveDetails d WHERE d.PaymentReceiveID = p.PaymentReceiveID) u
            OUTER APPLY (SELECT TOP (1) x.PaymentModeName FROM dbo.Sales_Def_PaymentMode x WHERE x.PaymentModeID = p.PaymentModeCode) m
            WHERE p.Amount - ISNULL(u.Used, 0) > 0
        ) q
        ORDER BY CASE WHEN q.Ord = 2 THEN 1 ELSE 0 END, q.AccCode, q.Ord, q.VoucherDate, q.Id;
    END
END
GO
