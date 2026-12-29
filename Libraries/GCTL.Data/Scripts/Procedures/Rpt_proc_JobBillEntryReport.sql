/* =====================================================================================
   Rpt_proc_JobBillEntryReport
   One procedure for the whole Job Bill Entry Report. Every mode uses the same filters and the
   same charge classes, so grid, cards and PDF always agree.
     @Mode = 'OPTIONS'  branches, shipment modes, customers and bill numbers for the filters
             'SUMMARY'  the cards above the grid
             'GRID'     one page: 1. counts  2. rows
             'PRINT'    bill PDF: 1. bills  2. charges
   Due = net bill - payments received. (Before, a bill was 'paid' as soon as it had a voucher.)
   Replaces SP_JobBillEntryReport_PrintData.
   Safe to run multiple times.
   ===================================================================================== */
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE [dbo].[Rpt_proc_JobBillEntryReport]
    @Mode            NVARCHAR(10),
    @FromDate        DATE          = NULL,
    @ToDate          DATE          = NULL,
    @BranchCode      NVARCHAR(20)  = NULL,
    @ShipmentModes   NVARCHAR(MAX) = NULL,      -- comma separated
    @CustomerIds     NVARCHAR(MAX) = NULL,
    @BillNos         NVARCHAR(MAX) = NULL,
    @SelectedBillNos NVARCHAR(MAX) = NULL,      -- PRINT: only the ticked bills
    @SearchTerm      NVARCHAR(200) = NULL,
    @PageNumber      INT           = 1,
    @PageSize        INT           = 10,        -- -1 = all
    @SortColumn      NVARCHAR(50)  = NULL,
    @SortOrder       NVARCHAR(4)   = N'desc'
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @Where NVARCHAR(MAX) = N' WHERE 1 = 1', @Search NVARCHAR(400) = N'', @From NVARCHAR(100) = N' FROM dbo.CF_BillEntry b', @Sql NVARCHAR(MAX), @Order NVARCHAR(300), @Like NVARCHAR(420),
            @Dir NVARCHAR(5) = CASE WHEN LOWER(@SortOrder) = N'asc' THEN N' ASC' ELSE N' DESC' END, @Total INT = 0, @Filtered INT = 0, @Offset INT = 0, @Dummy INT;

    SET @BranchCode      = CASE WHEN UPPER(LTRIM(RTRIM(@BranchCode))) IN (N'', N'ALL') THEN NULL ELSE LTRIM(RTRIM(@BranchCode)) END;
    SET @ShipmentModes   = NULLIF(LTRIM(RTRIM(@ShipmentModes)), N'');
    SET @CustomerIds     = NULLIF(LTRIM(RTRIM(@CustomerIds)), N'');
    SET @BillNos         = NULLIF(LTRIM(RTRIM(@BillNos)), N'');
    SET @SelectedBillNos = NULLIF(LTRIM(RTRIM(@SelectedBillNos)), N'');
    SET @SearchTerm      = NULLIF(LTRIM(RTRIM(@SearchTerm)), N'');

    /* ---------- filters: only the ones in use are added ---------- */
    IF @SelectedBillNos IS NOT NULL AND @Mode = N'PRINT'
        SET @Where += N' AND b.BillNo IN (SELECT LTRIM(RTRIM(value)) FROM STRING_SPLIT(@SelectedBillNos, N'',''))';
    ELSE
    BEGIN
        IF @FromDate IS NOT NULL SET @Where += N' AND b.BillDate >= @FromDate';
        IF @ToDate   IS NOT NULL SET @Where += N' AND b.BillDate < DATEADD(DAY, 1, @ToDate)';
        IF @BranchCode IS NOT NULL
            SET @Where += N' AND (b.CompanyCode = @BranchCode'
                        + CASE @BranchCode WHEN N'02' THEN N' OR b.JobNo LIKE N''%Ctg%''' WHEN N'03' THEN N' OR b.JobNo LIKE N''%Dha%'' OR b.ExpenseTypeID IN (N''0001'', N''0002'', N''0003'')' WHEN N'04' THEN N' OR b.JobNo LIKE N''%Pangaon%''' ELSE N'' END + N')';
        IF @Mode <> N'OPTIONS'
        BEGIN
            IF @ShipmentModes IS NOT NULL SET @Where += N' AND b.ExpenseTypeID IN (SELECT LTRIM(RTRIM(value)) FROM STRING_SPLIT(@ShipmentModes, N'',''))';
            IF @CustomerIds   IS NOT NULL SET @Where += N' AND b.CustomerID IN (SELECT LTRIM(RTRIM(value)) FROM STRING_SPLIT(@CustomerIds, N'',''))';
            IF @BillNos       IS NOT NULL SET @Where += N' AND b.BillNo IN (SELECT LTRIM(RTRIM(value)) FROM STRING_SPLIT(@BillNos, N'',''))';
            IF @SearchTerm    IS NOT NULL
            BEGIN
                SET @Like = N'%' + REPLACE(REPLACE(REPLACE(@SearchTerm, N'[', N'[[]'), N'%', N'[%]'), N'_', N'[_]') + N'%';
                SET @Search = N' AND (b.BillNo LIKE @Like OR b.JobNo LIKE @Like OR b.MaterialDescription LIKE @Like)';
            END
        END
    END

    DECLARE @Params NVARCHAR(MAX) = N'@FromDate DATE, @ToDate DATE, @BranchCode NVARCHAR(20), @ShipmentModes NVARCHAR(MAX), @CustomerIds NVARCHAR(MAX), @BillNos NVARCHAR(MAX), @SelectedBillNos NVARCHAR(MAX), @Like NVARCHAR(420), @Offset INT, @Fetch INT, @Cnt INT OUTPUT';

    /* ================================= OPTIONS ================================= */
    IF @Mode = N'OPTIONS'
    BEGIN
        CREATE TABLE #O (BillNo NVARCHAR(50) COLLATE DATABASE_DEFAULT, ExpenseTypeID NVARCHAR(50) COLLATE DATABASE_DEFAULT, CustomerID NVARCHAR(50) COLLATE DATABASE_DEFAULT);
        SET @Sql = N'INSERT INTO #O SELECT b.BillNo, b.ExpenseTypeID, b.CustomerID' + @From + @Where + N' OPTION (RECOMPILE);';
        EXEC sp_executesql @Sql, @Params, @FromDate, @ToDate, @BranchCode, @ShipmentModes, @CustomerIds, @BillNos, @SelectedBillNos, @Like, 0, 0, @Dummy OUTPUT;

        SELECT BranchCode AS Code, BranchName AS Name FROM dbo.Core_Branch WHERE BranchCode <> N'' AND BranchName <> N'' ORDER BY BranchName;

        SELECT o.Code, COALESCE(NULLIF(t.ExpenseType, N''), o.Code) AS Name
        FROM (SELECT DISTINCT ExpenseTypeID AS Code FROM #O WHERE ExpenseTypeID <> N'') o
        OUTER APPLY (SELECT TOP (1) x.ExpenseType FROM dbo.CF_Def_ExpenseType x WHERE x.ExpenseTypeID = o.Code) t ORDER BY Name;

        /* each list follows the choices made before it */
        IF @ShipmentModes IS NOT NULL DELETE FROM #O WHERE ISNULL(ExpenseTypeID, N'') NOT IN (SELECT LTRIM(RTRIM(value)) FROM STRING_SPLIT(@ShipmentModes, N','));
        SELECT o.Code, COALESCE(NULLIF(c.CustomerName, N''), o.Code) AS Name
        FROM (SELECT DISTINCT CustomerID AS Code FROM #O WHERE CustomerID <> N'') o
        OUTER APPLY (SELECT TOP (1) x.CustomerName FROM dbo.Sales_Customer x WHERE x.CustomerID = o.Code) c ORDER BY Name;

        IF @CustomerIds IS NOT NULL DELETE FROM #O WHERE ISNULL(CustomerID, N'') NOT IN (SELECT LTRIM(RTRIM(value)) FROM STRING_SPLIT(@CustomerIds, N','));
        SELECT DISTINCT BillNo FROM #O WHERE BillNo <> N'' ORDER BY BillNo;
        RETURN;
    END

    /* ================================= SUMMARY ================================= */
    IF @Mode = N'SUMMARY'
    BEGIN
        SET @Sql = N'
        SELECT b.TC, b.BillNo, b.BillDate, ISNULL(b.BillAmount, 0) - ISNULL(b.SpecialDiscount, 0) AS Net INTO #S' + @From + @Where + @Search + N' OPTION (RECOMPILE);
        SELECT COUNT(*) AS TotalBillCount, ISNULL(SUM(s.Net), 0) AS NetServiceValue,
               ISNULL(SUM(s.Net - ISNULL(r.Received, 0)), 0) AS TotalDueOutstanding,
               ISNULL(MAX(l.Net), 0) AS LastServiceValue, ISNULL(FORMAT(MAX(l.BillDate), ''dd MMM yyyy'', ''en-US''), ''-'') AS LastServiceDate, ISNULL(NULLIF(MAX(l.BillNo), N''''), N''-'') AS LastBillNo
        FROM #S s
        LEFT JOIN (SELECT p.InvoiceNo, SUM(p.Amount) AS Received FROM dbo.PaymentReceiveDetails p GROUP BY p.InvoiceNo) r ON r.InvoiceNo = s.BillNo
        LEFT JOIN (SELECT TOP (1) TC, Net, BillDate, BillNo FROM #S ORDER BY BillDate DESC, TC DESC) l ON l.TC = s.TC;';
        EXEC sp_executesql @Sql, @Params, @FromDate, @ToDate, @BranchCode, @ShipmentModes, @CustomerIds, @BillNos, @SelectedBillNos, @Like, 0, 0, @Dummy OUTPUT;
        RETURN;
    END

    /* ============================= GRID and PRINT ============================= */
    SET @Sql = N'SELECT @Cnt = COUNT(*)' + @From + @Where + N' OPTION (RECOMPILE);';
    EXEC sp_executesql @Sql, @Params, @FromDate, @ToDate, @BranchCode, @ShipmentModes, @CustomerIds, @BillNos, @SelectedBillNos, @Like, 0, 0, @Total OUTPUT;
    SET @Filtered = @Total;
    IF @Search <> N'' AND @Total > 0
    BEGIN
        SET @Sql = N'SELECT @Cnt = COUNT(*)' + @From + @Where + @Search + N' OPTION (RECOMPILE);';
        EXEC sp_executesql @Sql, @Params, @FromDate, @ToDate, @BranchCode, @ShipmentModes, @CustomerIds, @BillNos, @SelectedBillNos, @Like, 0, 0, @Filtered OUTPUT;
    END

    CREATE TABLE #Page (Seq INT IDENTITY(1,1) PRIMARY KEY, TC NUMERIC(18,0) NOT NULL);
    SET @Order = CASE LOWER(ISNULL(@SortColumn, N''))
            WHEN N'totalamount' THEN N'b.BillAmount' WHEN N'billamount' THEN N'b.BillAmount' WHEN N'deduction' THEN N'b.SpecialDiscount' WHEN N'specialdiscount' THEN N'b.SpecialDiscount' WHEN N'docweight' THEN N'b.DocWeight' WHEN N'netamount' THEN N'ISNULL(b.BillAmount, 0) - ISNULL(b.SpecialDiscount, 0)'
            WHEN N'weight' THEN N'b.DocWeight' WHEN N'quantity' THEN N'b.Quantity' WHEN N'billno' THEN N'b.BillNo' WHEN N'jobno' THEN N'b.JobNo' WHEN N'materialdescription' THEN N'LEFT(b.MaterialDescription, 200)'
            WHEN N'billdate' THEN N'b.BillDate' ELSE N'' END;
    SET @Order = CASE WHEN @Order = N'' OR @Mode = N'PRINT' THEN N'b.BillDate DESC, b.TC DESC' ELSE @Order + @Dir + N', b.TC DESC' END;

    IF @Filtered > 0
    BEGIN
        IF ISNULL(@PageNumber, 0) < 1 SET @PageNumber = 1;
        IF @PageSize IS NULL OR @PageSize = 0 SET @PageSize = 10;
        IF @PageSize < 0 OR @Mode = N'PRINT' BEGIN SET @PageNumber = 1; SET @PageSize = @Filtered; END
        ELSE IF CAST(@PageNumber - 1 AS BIGINT) * @PageSize >= @Filtered SET @PageNumber = (@Filtered - 1) / @PageSize + 1;
        SET @Offset = (@PageNumber - 1) * @PageSize;
        SET @Sql = N'INSERT INTO #Page (TC) SELECT b.TC' + @From + @Where + @Search + N' ORDER BY ' + @Order + N' OFFSET @Offset ROWS FETCH NEXT @Fetch ROWS ONLY OPTION (RECOMPILE);';
        EXEC sp_executesql @Sql, @Params, @FromDate, @ToDate, @BranchCode, @ShipmentModes, @CustomerIds, @BillNos, @SelectedBillNos, @Like, @Offset, @PageSize, @Dummy OUTPUT;
    END

    /* charges of these bills, classified once for grid and PDF
       4 receiptable, 6 non-receiptable, 7 transport, 8 agency heads, 9 minimum commission, 2 commission on invoice value */
    CREATE TABLE #Charge (BillNo NVARCHAR(50) COLLATE DATABASE_DEFAULT, ExpenseHead NVARCHAR(600) COLLATE DATABASE_DEFAULT, BillAmount DECIMAL(18,2), IsReceiptable INT, Id NUMERIC(18,0));
    CREATE CLUSTERED INDEX IX_Charge ON #Charge (BillNo);

    INSERT INTO #Charge
    SELECT c.BillNo, LTRIM(RTRIM(CONCAT(COALESCE(NULLIF(c.BillHead, N''), h.CHCHead), N' ', c.CHCHeadDescription))), c.BillAmount,
           CASE WHEN c.CHCID IN (N'00007', N'00021') THEN 8 WHEN LEFT(COALESCE(NULLIF(c.IsReceiptable, N''), h.IsReceiptable), 1) = N'Y' THEN 4 ELSE 6 END, c.TC
    FROM #Page k INNER JOIN dbo.CF_BillEntry b ON b.TC = k.TC
    INNER JOIN dbo.CF_BillEntryDetails_CHCHead c ON c.BillNo = b.BillNo
    OUTER APPLY (SELECT TOP (1) x.CHCHead, x.IsReceiptable FROM dbo.CustomerHandilingCharge x WHERE x.CHCID = c.CHCID) h
    WHERE c.BillAmount > 0;

    INSERT INTO #Charge
    SELECT c.BillNo, COALESCE(NULLIF(h.ExpenseHead, N''), c.BillHead), a.Amount, CASE WHEN h.ServiceTypeID = N'0003' THEN 7 WHEN h.IsReceiptable LIKE N'Y%' THEN 4 ELSE 6 END, c.TC
    FROM #Page k INNER JOIN dbo.CF_BillEntry b ON b.TC = k.TC
    INNER JOIN dbo.CF_BillEntryDetails c ON c.BillNo = b.BillNo
    CROSS APPLY (SELECT CASE WHEN c.ExpenseBillAmount > 0 THEN c.ExpenseBillAmount ELSE c.ActualAmount END AS Amount) a
    OUTER APPLY (SELECT TOP (1) x.ExpenseHead, x.ServiceTypeID, x.IsReceiptable FROM dbo.CF_Def_ExpenseHead x WHERE x.ExpenseHeadID = c.ExpenseHeadID) h
    WHERE a.Amount > 0;

    /* agency commission: the higher of the minimum and the percentage on invoice value */
    INSERT INTO #Charge
    SELECT b.BillNo, CASE WHEN i.OnInv > ISNULL(b.MinimumAgencyCommission, 0) THEN CONCAT(N'On Invoice Value (', CAST(ROUND(ISNULL(b.LCValue, 0) * ISNULL(b.FOBValueBDT, 1), 2) AS DECIMAL(18,2)), N' X ', b.OnInvoiceValue, N'%)')
                          WHEN b.OnInvoiceValue > 0 THEN CONCAT(N'Agency Commission (', b.OnInvoiceValue, N'%)') ELSE N'Agency Commission' END,
           CASE WHEN i.OnInv > ISNULL(b.MinimumAgencyCommission, 0) THEN i.OnInv ELSE b.MinimumAgencyCommission END, CASE WHEN i.OnInv > ISNULL(b.MinimumAgencyCommission, 0) THEN 2 ELSE 9 END, 0
    FROM #Page k INNER JOIN dbo.CF_BillEntry b ON b.TC = k.TC
    OUTER APPLY (SELECT TOP (1) x.LCValue FROM dbo.Sep_Documentation x WHERE x.JobNo = b.JobNo) d
    CROSS APPLY (SELECT CAST((ISNULL(b.OnInvoiceValue, 0) * ISNULL(NULLIF(b.LCValue, 0), ISNULL(d.LCValue, 0)) * ISNULL(b.FOBValueBDT, 1) / 100.0) AS DECIMAL(18,2)) AS OnInv) i
    WHERE i.OnInv > 0 OR b.MinimumAgencyCommission > 0;

    IF @Mode = N'PRINT'
    BEGIN
        DECLARE @DefaultCompany NVARCHAR(100) = (SELECT TOP 1 CompanyName FROM dbo.Core_Company WHERE CompanyCode = '001');

        SELECT 
            ISNULL(@DefaultCompany, 'Formosa Logistics Limited') AS CompanyName,
            '21, Hazaribagh, Dhaka-1209' AS CompanyAddress,
            bi.BillNo,
            CASE WHEN bi.BillDate IS NULL OR CONVERT(VARCHAR(10), bi.BillDate, 103) = '01/01/1900' THEN '' 
                 ELSE CONVERT(VARCHAR(10), bi.BillDate, 103) END AS BillDate,
            ISNULL(bi.JobNo, '') AS JobNo,
            ISNULL(cus.CustomerName, ISNULL(cus.CustomerCompany, '')) AS CustomerName,
            ISNULL(NULLIF(bi.Address, ''), ISNULL(cus.CustomerAddress, '')) AS CustomerAddress,
            ISNULL(NULLIF(bi.MaterialDescription, ''), ISNULL(d.MaterialDescription, '')) AS MaterialDescription,

            -- Quantities & Units
            CASE WHEN bi.Quantity IS NOT NULL THEN CONCAT(FORMAT(bi.Quantity, '0.00'), ' ', ISNULL(ut3.UnitTypeName, ''))
                 WHEN d.Quntity1 IS NOT NULL THEN CONCAT(FORMAT(d.Quntity1, '0.00'), ' ', ISNULL(ut3.UnitTypeName, ''))
                 ELSE '' END AS Quantity,

            CASE WHEN d.PackingQuantity IS NOT NULL THEN CONCAT(FORMAT(d.PackingQuantity, '0.00'), ' ', ISNULL(ut5.UnitTypeName, ''))
                 ELSE '0.00' END AS PackingQuantity,

            CASE WHEN bi.DocWeight IS NOT NULL THEN CONCAT(FORMAT(bi.DocWeight, '0.00'), ' ', ISNULL(ut4.UnitTypeName, ''))
                 WHEN d.Quntity2 IS NOT NULL THEN CONCAT(FORMAT(d.Quntity2, '0.00'), ' ', ISNULL(ut4.UnitTypeName, ''))
                 ELSE '' END AS Weight,

            -- Document Info
            ISNULL(NULLIF(bi.BLNo, ''), ISNULL(d.BillNo, '')) AS BlNo,
            CASE WHEN bi.BLDate IS NOT NULL AND CONVERT(VARCHAR(10), bi.BLDate, 103) <> '01/01/1900' THEN CONVERT(VARCHAR(10), bi.BLDate, 103)
                 WHEN d.BLDate IS NOT NULL AND CONVERT(VARCHAR(10), d.BLDate, 103) <> '01/01/1900' THEN CONVERT(VARCHAR(10), d.BLDate, 103)
                 ELSE '' END AS BlDate,

            ISNULL(NULLIF(bi.BENo, ''), ISNULL(d.BENo, '')) AS BeNo,
            CASE WHEN bi.BEDate IS NOT NULL AND CONVERT(VARCHAR(10), bi.BEDate, 103) <> '01/01/1900' THEN CONVERT(VARCHAR(10), bi.BEDate, 103)
                 WHEN d.BEDate IS NOT NULL AND CONVERT(VARCHAR(10), d.BEDate, 103) <> '01/01/1900' THEN CONVERT(VARCHAR(10), d.BEDate, 103)
                 ELSE '' END AS BeDate,

            ISNULL(NULLIF(bi.InvNo, ''), ISNULL(d.InvoiceNo, '')) AS InvoiceNo,
            CASE WHEN bi.InvDate IS NOT NULL AND CONVERT(VARCHAR(10), bi.InvDate, 103) <> '01/01/1900' THEN CONVERT(VARCHAR(10), bi.InvDate, 103)
                 WHEN d.InvoiceDate IS NOT NULL AND CONVERT(VARCHAR(10), d.InvoiceDate, 103) <> '01/01/1900' THEN CONVERT(VARCHAR(10), d.InvoiceDate, 103)
                 ELSE '' END AS InvoiceDate,

            ISNULL(d.ExpNo, '') AS ExpNo,
            CASE WHEN d.ExpDate IS NOT NULL AND CONVERT(VARCHAR(10), d.ExpDate, 103) <> '01/01/1900' THEN CONVERT(VARCHAR(10), d.ExpDate, 103)
                 ELSE '' END AS ExpDate,

            ISNULL(d.HAWB, '') AS HawbNo,
            ISNULL(dest.PortName, ISNULL(bi.Destination, '')) AS Destination,

            CASE WHEN bi.DocRecvDate IS NOT NULL AND CONVERT(VARCHAR(10), bi.DocRecvDate, 103) <> '01/01/1900' THEN CONVERT(VARCHAR(10), bi.DocRecvDate, 103)
                 WHEN d.DocReceivedDate IS NOT NULL AND CONVERT(VARCHAR(10), d.DocReceivedDate, 103) <> '01/01/1900' THEN CONVERT(VARCHAR(10), d.DocReceivedDate, 103)
                 ELSE '' END AS DocRecvDate,

            CASE WHEN bi.ArrivalDate IS NOT NULL AND CONVERT(VARCHAR(10), bi.ArrivalDate, 103) <> '01/01/1900' THEN CONVERT(VARCHAR(10), bi.ArrivalDate, 103)
                 WHEN d.ATA IS NOT NULL AND CONVERT(VARCHAR(10), d.ATA, 103) <> '01/01/1900' THEN CONVERT(VARCHAR(10), d.ATA, 103)
                 ELSE '' END AS ArrivalDate,

            CASE WHEN bi.DeliveryDate IS NOT NULL AND CONVERT(VARCHAR(10), bi.DeliveryDate, 103) <> '01/01/1900' THEN CONVERT(VARCHAR(10), bi.DeliveryDate, 103)
                 WHEN d.DateOfClearence IS NOT NULL AND CONVERT(VARCHAR(10), d.DateOfClearence, 103) <> '01/01/1900' THEN CONVERT(VARCHAR(10), d.DateOfClearence, 103)
                 ELSE '' END AS DeliveryDate,

            ISNULL(NULLIF(d.LCNo, ''), ISNULL(d.LCANo, '')) AS LcNo,
            CASE WHEN d.LCDate IS NOT NULL AND CONVERT(VARCHAR(10), d.LCDate, 103) <> '01/01/1900' THEN CONVERT(VARCHAR(10), d.LCDate, 103)
                 ELSE '' END AS LcDate,

            ISNULL(curr.ShortName, ISNULL(curr.CurrencyName, ISNULL(bi.InvoiceCurrencyId, 'USD'))) AS Currency,
            ISNULL(bi.InvoiceValue, d.InvoiceValue) AS InvoiceValue,
            ISNULL(bi.AssessableValue, d.AssessableValue) AS AssessableValue,

            bi.BillAmount,
            bi.SpecialDiscount,
            bi.Remarks
        FROM #Page k
        INNER JOIN dbo.CF_BillEntry bi ON bi.TC = k.TC
        OUTER APPLY (SELECT TOP (1) * FROM dbo.Sep_Documentation x WHERE x.JobNo = bi.JobNo) d
        OUTER APPLY (SELECT TOP (1) * FROM dbo.Sales_Customer x WHERE x.CustomerID = COALESCE(NULLIF(bi.CustomerID, ''), d.CustomerID)) cus
        LEFT JOIN dbo.Sales_Def_PortName dest ON bi.Destination = dest.PortNameId
        LEFT JOIN dbo.CA_Def_Currency curr ON COALESCE(NULLIF(bi.InvoiceCurrencyId, ''), d.InvoiceCurrencyId) = curr.CurrencyId
        LEFT JOIN dbo.RMG_Prod_Def_UnitType ut3 ON COALESCE(NULLIF(bi.QunitTypeId, ''), d.Unit1) = ut3.UnitTypID
        LEFT JOIN dbo.RMG_Prod_Def_UnitType ut4 ON COALESCE(NULLIF(bi.WunitTypeId, ''), d.Unit2) = ut4.UnitTypID
        LEFT JOIN dbo.RMG_Prod_Def_UnitType ut5 ON d.PackingUnitType = ut5.UnitTypID
        ORDER BY k.Seq;

        SELECT BillNo, ExpenseHead, BillAmount, IsReceiptable FROM #Charge ORDER BY BillNo, IsReceiptable, Id;
        RETURN;
    END

    SELECT @Total AS TotalCount, @Filtered AS FilteredCount;

    SELECT @Offset + k.Seq AS Sl, b.BillNo, ISNULL(CONVERT(NVARCHAR(10), b.BillDate, 103), N'-') AS BillDate, ISNULL(b.JobNo, N'-') AS JobNo, COALESCE(NULLIF(b.MaterialDescription, N''), N'-') AS MaterialDescription,
           CASE WHEN q.Qty <> 0 THEN CONCAT(FORMAT(q.Qty, '0.##'), N' ', u1.UnitTypeName) ELSE N'-' END AS Quantity, CASE WHEN q.Wt <> 0 THEN CONCAT(FORMAT(q.Wt, '0.##'), N' ', u2.UnitTypeName) ELSE N'-' END AS Weight,
           ISNULL(c.Rec, 0) AS ReceiptableAmount, ISNULL(c.NonRec, 0) AS NonReceiptableAmount, ISNULL(c.Transport, 0) AS TransportAmount, ISNULL(c.Agency, 0) AS AgencyCommission,
           ISNULL(b.BillAmount, 0) AS TotalAmount, ISNULL(b.SpecialDiscount, 0) AS Deduction, n.Net AS NetAmount, n.Net - r.Received AS DueAmount, ISNULL(v.VoucherNo, N'') AS VoucherNo
    FROM #Page k
    INNER JOIN dbo.CF_BillEntry b ON b.TC = k.TC
    CROSS APPLY (SELECT ISNULL(b.BillAmount, 0) - ISNULL(b.SpecialDiscount, 0) AS Net) n
    OUTER APPLY (SELECT TOP (1) x.Quntity1, x.Unit1, x.Quntity2, x.Unit2 FROM dbo.Sep_Documentation x WHERE x.JobNo = b.JobNo) d
    CROSS APPLY (SELECT COALESCE(b.Quantity, d.Quntity1) AS Qty, COALESCE(b.DocWeight, d.Quntity2) AS Wt) q
    OUTER APPLY (SELECT TOP (1) x.UnitTypeName FROM dbo.RMG_Prod_Def_UnitType x WHERE x.UnitTypID = COALESCE(NULLIF(b.QUnitTypeID, N''), d.Unit1)) u1
    OUTER APPLY (SELECT TOP (1) x.UnitTypeName FROM dbo.RMG_Prod_Def_UnitType x WHERE x.UnitTypID = COALESCE(NULLIF(b.WUnitTypeID, N''), d.Unit2)) u2
    OUTER APPLY (SELECT SUM(CASE WHEN x.IsReceiptable = 4 THEN x.BillAmount END) AS Rec, SUM(CASE WHEN x.IsReceiptable = 6 THEN x.BillAmount END) AS NonRec, SUM(CASE WHEN x.IsReceiptable = 7 THEN x.BillAmount END) AS Transport,
                        SUM(CASE WHEN x.IsReceiptable IN (2, 8, 9) THEN x.BillAmount END) AS Agency FROM #Charge x WHERE x.BillNo = b.BillNo) c
    OUTER APPLY (SELECT ISNULL(SUM(x.Amount), 0) AS Received FROM dbo.PaymentReceiveDetails x WHERE x.InvoiceNo = b.BillNo) r
    OUTER APPLY dbo.fn_Acc_SourceVoucher(N'BILL', b.BillNo) v
    ORDER BY k.Seq;
END
GO
