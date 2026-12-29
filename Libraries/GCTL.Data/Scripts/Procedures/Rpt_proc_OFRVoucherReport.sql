/* =====================================================================================
   Rpt_proc_OFRVoucherReport
   One report procedure for both interfaces.
     @ReportType = 'VOUCHER'  journal voucher(s): JV view and printable Voucher Report
     @ReportType = 'LEDGER'   job ledger: every advance and employee account the job used
     @Screen     = 'APPROVAL' | 'ADJUST' | 'BOTH'
     @OFRNos     = one requisition, or several separated by commas
   Result set 1: company   2: vouchers   3: voucher lines or ledger lines
   Safe to run multiple times.
   ===================================================================================== */
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE [dbo].[Rpt_proc_OFRVoucherReport]
    @ReportType NVARCHAR(10) = N'VOUCHER',
    @Screen     NVARCHAR(10) = N'BOTH',
    @OFRNos     NVARCHAR(MAX)
AS
BEGIN
    SET NOCOUNT ON;

    CREATE TABLE #V (
        VoucherEntryCodeNo NVARCHAR(50) COLLATE DATABASE_DEFAULT PRIMARY KEY, IsAdjust BIT, OFRNo NVARCHAR(50) COLLATE DATABASE_DEFAULT,
        JobNo NVARCHAR(50) COLLATE DATABASE_DEFAULT, ExpenseTypeID NVARCHAR(50) COLLATE DATABASE_DEFAULT, VoucherNo NVARCHAR(50) COLLATE DATABASE_DEFAULT, VoucherDate DATETIME,
        Narration NVARCHAR(MAX) COLLATE DATABASE_DEFAULT, IsApproved NVARCHAR(50) COLLATE DATABASE_DEFAULT, ApprovedBy NVARCHAR(50) COLLATE DATABASE_DEFAULT,
        LUser NVARCHAR(100) COLLATE DATABASE_DEFAULT, CompanyCode NVARCHAR(50) COLLATE DATABASE_DEFAULT, VoucherType_Code NVARCHAR(50) COLLATE DATABASE_DEFAULT);

    INSERT INTO #V
    SELECT v.VoucherEntryCodeNo, s.IsAdjust, e.OFRNo, e.JobNo, e.ExpenseTypeID, v.VoucherNo, v.VoucherDate, v.Narration,
           v.IsApproved, v.ApprovedBy, LTRIM(RTRIM(v.LUser)), COALESCE(NULLIF(v.Main_CompanyCode, N''), v.CompanyCode), v.VoucherType_Code
    FROM (SELECT DISTINCT LTRIM(RTRIM(value)) AS OFRNo FROM STRING_SPLIT(@OFRNos, N',') WHERE LTRIM(RTRIM(value)) <> N'') i
    INNER JOIN dbo.CF_OperationalFundRequisitionEntry e ON e.OFRNo = i.OFRNo
    CROSS JOIN (SELECT CAST(0 AS BIT) AS IsAdjust UNION ALL SELECT CAST(1 AS BIT)) s
    CROSS APPLY dbo.fn_OFR_Voucher(e.JobNo, s.IsAdjust) v
    WHERE @Screen = N'BOTH' OR @ReportType = N'LEDGER' OR s.IsAdjust = CASE WHEN @Screen = N'ADJUST' THEN 1 ELSE 0 END;

    /* 1. company */
    SELECT TOP (1) c.CompanyName, c.Address1 AS Address, c.Phone1 AS Phone, c.Email
    FROM dbo.Core_Company c
    ORDER BY CASE WHEN c.CompanyCode = (SELECT TOP (1) CompanyCode FROM #V) THEN 0 ELSE 1 END, c.CompanyCode;

    /* 2. vouchers */
    SELECT v.VoucherEntryCodeNo, v.VoucherNo, v.VoucherDate, v.Narration, v.IsAdjust, v.OFRNo, v.JobNo,
           COALESCE(vt.Description, N'Journal Voucher') AS VoucherTypeName,
           c.CustomerName, t.ExpenseType AS ShipmentMode,
           CASE WHEN v.IsApproved = N'Y' THEN N'Approved' ELSE N'Pending approval' END AS Status,
           COALESCE(NULLIF(LTRIM(RTRIM(ISNULL(p.FirstName, N'') + N' ' + ISNULL(p.LastName, N''))), N''), v.LUser) AS PreparedBy,
           CASE WHEN v.IsApproved = N'Y' THEN COALESCE(NULLIF(LTRIM(RTRIM(ISNULL(a.FirstName, N'') + N' ' + ISNULL(a.LastName, N''))), N''), v.ApprovedBy) END AS ApprovedByName,
           s.TotalDebit, s.TotalCredit
    FROM #V v
    LEFT JOIN dbo.Sep_Documentation d ON d.JobNo = v.JobNo
    LEFT JOIN dbo.Sales_Customer c ON c.CustomerID = d.CustomerID
    LEFT JOIN dbo.CF_Def_ExpenseType t ON t.ExpenseTypeID = v.ExpenseTypeID
    OUTER APPLY (SELECT TOP (1) i.Description FROM dbo.Acc_VoucherType i WHERE i.VoucherType_Code = v.VoucherType_Code) vt
    OUTER APPLY (SELECT TOP (1) i.FirstName, i.LastName FROM dbo.Core_UserInfo i WHERE i.username = v.LUser) p
    OUTER APPLY (SELECT TOP (1) i.FirstName, i.LastName FROM dbo.Core_UserInfo i WHERE i.username = v.ApprovedBy) a
    OUTER APPLY (SELECT SUM(i.DebitAmount) AS TotalDebit, SUM(i.CreditAmount) AS TotalCredit
                 FROM dbo.Acc_VoucherEntryDetails i WHERE i.VoucherEntryCodeNo = v.VoucherEntryCodeNo) s
    ORDER BY v.OFRNo, v.IsAdjust;

    /* 3a. voucher lines */
    IF @ReportType = N'VOUCHER'
        SELECT v.VoucherEntryCodeNo, ROW_NUMBER() OVER (PARTITION BY v.VoucherEntryCodeNo ORDER BY CASE WHEN x.DebitAmount > 0 THEN 0 ELSE 1 END, x.autoId) AS SN,
               x.AccCode,
               /* older vouchers carry the head id, e.g. LABOUR BILL (056) */
               CASE WHEN x.AccCode LIKE N'301%' AND RTRIM(x.Description) LIKE N'%([0-9][0-9][0-9])' THEN RTRIM(LEFT(RTRIM(x.Description), LEN(RTRIM(x.Description)) - 5)) ELSE x.Description END AS AccName, ISNULL(x.DebitAmount, 0) AS Debit, ISNULL(x.CreditAmount, 0) AS Credit
        FROM #V v
        INNER JOIN dbo.Acc_VoucherEntryDetails x ON x.VoucherEntryCodeNo = v.VoucherEntryCodeNo
        ORDER BY v.VoucherEntryCodeNo, CASE WHEN x.DebitAmount > 0 THEN 0 ELSE 1 END, x.autoId;     -- debit entries first

    /* 3b. job ledger: advance, employee, cash and bank accounts, with every voucher of the job */
    ELSE
        SELECT q.AccCode, q.AccName, q.VoucherDate, q.VoucherNo, q.Narration, q.CounterHead, q.Debit, q.Credit,
               SUM(q.Debit - q.Credit) OVER (PARTITION BY q.AccCode ORDER BY q.VoucherDate, q.autoId ROWS UNBOUNDED PRECEDING) AS Balance
        FROM (
            SELECT x.AccCode, COALESCE(CASE WHEN x.AccCode LIKE N'10200400003%' THEN NULLIF(x.Description, '') END, LTRIM(RTRIM(g.GeneralLedgerName)), x.Description) AS AccName, v.VoucherDate, v.VoucherNo, v.Narration,
                   ISNULL(x.DebitAmount, 0) AS Debit, ISNULL(x.CreditAmount, 0) AS Credit, x.autoId,
                   o.CounterHead
            FROM (SELECT DISTINCT JobNo FROM #V) j
            INNER JOIN dbo.Acc_VoucherEntry v ON v.InvoiceNo = j.JobNo AND ISNULL(v.IsActive, N'Y') <> N'0'
            INNER JOIN dbo.Acc_VoucherEntryDetails x ON x.VoucherEntryCodeNo = v.VoucherEntryCodeNo
            LEFT JOIN dbo.Acc_GeneralLedger g ON g.GeneralLedgerCodeNo = x.AccCode
            OUTER APPLY (SELECT CASE WHEN COUNT(*) = 1 THEN MAX(y.Description) ELSE N'(as per details)' END AS CounterHead
                         FROM dbo.Acc_VoucherEntryDetails y
                         WHERE y.VoucherEntryCodeNo = v.VoucherEntryCodeNo
                           AND ((x.DebitAmount > 0 AND y.CreditAmount > 0) OR (x.CreditAmount > 0 AND y.DebitAmount > 0))) o
            WHERE x.AccCode LIKE N'102%'
        ) q
        ORDER BY CASE WHEN q.AccCode LIKE N'10200300001%' THEN 0 WHEN q.AccCode LIKE N'10200300004%' THEN 1 ELSE 2 END,
                 q.AccCode, q.VoucherDate, q.autoId;
END
GO
