/* =====================================================================================
   usp_PaymentReceive_GetGrid
   One procedure for the three grids of Payment Receive Entry, with paging, search and sorting in SQL.
     @Grid = 'CUSTOMER'  customers with sales, due and advance
             'DUE'       unpaid bills of @CustomerId, oldest first, with totals of all of them.
                         DueBefore = due of all older bills, so the screen can show how an amount is
                         spread without loading every bill. While editing (@PaymentId) the bills of
                         that payment are included and its own amount is not counted as received
             'RECEIVED'  payments between @DateFrom and @DateTo with voucher number and status
   Due = bill amount - special discount - received.
   Result set 1: TotalCount, FilteredCount (DUE also TotalAmount, TotalDue)   2: rows of the requested page
   Safe to run multiple times.
   ===================================================================================== */
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE [dbo].[usp_PaymentReceive_GetGrid]
    @Grid       NVARCHAR(10),
    @PageNumber INT           = 1,
    @PageSize   INT           = 10,          -- -1 = all
    @SearchTerm NVARCHAR(200) = NULL,
    @SortColumn NVARCHAR(50)  = NULL,
    @SortOrder  NVARCHAR(4)   = N'desc',
    @CustomerId NVARCHAR(50)  = NULL,
    @PaymentId  NVARCHAR(50)  = NULL,
    @DateFrom   DATE          = NULL,
    @DateTo     DATE          = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET @SearchTerm = NULLIF(LTRIM(RTRIM(@SearchTerm)), N'');
    SET @CustomerId = NULLIF(LTRIM(RTRIM(@CustomerId)), N'');
    IF ISNULL(@PageNumber, 0) < 1 SET @PageNumber = 1;
    IF @PageSize IS NULL OR @PageSize = 0 SET @PageSize = 10;

    DECLARE @From NVARCHAR(200), @Where NVARCHAR(MAX) = N' 1 = 1', @Search NVARCHAR(MAX) = N'', @Order NVARCHAR(400), @Sort NVARCHAR(50) = LOWER(ISNULL(@SortColumn, N'')),
            @Dir NVARCHAR(5) = CASE WHEN LOWER(@SortOrder) = N'asc' THEN N' ASC' ELSE N' DESC' END,
            @Sql NVARCHAR(MAX), @Total INT = 0, @Filtered INT = 0, @Like NVARCHAR(420), @SearchDate DATE, @Offset INT = 0, @Dummy INT;

    CREATE TABLE #Keys (Seq INT IDENTITY(1,1) PRIMARY KEY, Id NUMERIC(18,0) NULL, CustomerID NVARCHAR(50) COLLATE DATABASE_DEFAULT NULL);
    CREATE TABLE #Cust (CustomerID NVARCHAR(50) COLLATE DATABASE_DEFAULT PRIMARY KEY);
    SET @PaymentId = ISNULL(@PaymentId, N'');
    IF @SearchTerm IS NOT NULL
    BEGIN
        SET @Like = N'%' + REPLACE(REPLACE(REPLACE(@SearchTerm, N'[', N'[[]'), N'%', N'[%]'), N'_', N'[_]') + N'%';
        SET @SearchDate = COALESCE(TRY_CONVERT(DATE, @SearchTerm, 103), TRY_CONVERT(DATE, @SearchTerm, 23));
    END

    /* ---------- due bills: read once, then one page is returned ---------- */
    IF @Grid = N'DUE'
    BEGIN
        CREATE TABLE #Due (Seq INT IDENTITY(1,1) PRIMARY KEY, BillNo NVARCHAR(100) COLLATE DATABASE_DEFAULT, BillDate DATETIME, Net DECIMAL(18,2), Received DECIMAL(18,2), DueBefore DECIMAL(18,2) NULL);
        INSERT INTO #Due (BillNo, BillDate, Net, Received)
        SELECT b.BillNo, b.BillDate, ISNULL(b.BillAmount, 0) - ISNULL(b.SpecialDiscount, 0), ISNULL(r.Received, 0)
        FROM dbo.CF_BillEntry b
        LEFT JOIN (SELECT i.InvoiceNo, SUM(i.Amount) AS Received
                   FROM dbo.PaymentReceiveDetails i INNER JOIN dbo.CF_BillEntry o ON o.BillNo = i.InvoiceNo
                   WHERE o.CustomerID = @CustomerId AND i.PaymentReceiveID <> @PaymentId GROUP BY i.InvoiceNo) r ON r.InvoiceNo = b.BillNo
        WHERE b.CustomerID = @CustomerId AND ISNULL(b.BillAmount, 0) - ISNULL(b.SpecialDiscount, 0) > ISNULL(r.Received, 0)
        ORDER BY b.BillDate, b.TC;

        UPDATE d SET d.DueBefore = s.Running - (d.Net - d.Received)
        FROM #Due d INNER JOIN (SELECT Seq, SUM(Net - Received) OVER (ORDER BY Seq ROWS UNBOUNDED PRECEDING) AS Running FROM #Due) s ON s.Seq = d.Seq;

        SELECT @Total = COUNT(*), @Filtered = COALESCE(SUM(CASE WHEN @Like IS NULL OR BillNo LIKE @Like OR CAST(BillDate AS DATE) = @SearchDate THEN 1 ELSE 0 END), 0) FROM #Due;
        IF @PageSize < 0 BEGIN SET @PageNumber = 1; SET @PageSize = @Total + 1; END
        ELSE IF @Filtered > 0 AND CAST(@PageNumber - 1 AS BIGINT) * @PageSize >= @Filtered SET @PageNumber = (@Filtered - 1) / @PageSize + 1;
        SET @Offset = (@PageNumber - 1) * @PageSize;

        SELECT @Total AS TotalCount, @Filtered AS FilteredCount, ISNULL(SUM(Net), 0) AS TotalAmount, ISNULL(SUM(Net - Received), 0) AS TotalDue FROM #Due;
        SELECT @CustomerId AS CustomerID, BillNo, CONVERT(NVARCHAR(10), BillDate, 103) AS BillDate, Net AS BillAmount, Received, Net - Received AS Due, DueBefore
        FROM #Due WHERE @Like IS NULL OR BillNo LIKE @Like OR CAST(BillDate AS DATE) = @SearchDate
        ORDER BY Seq OFFSET @Offset ROWS FETCH NEXT @PageSize ROWS ONLY;
        RETURN;
    END

    IF @Grid = N'CUSTOMER'
    BEGIN
        SET @From = N' FROM dbo.Sales_Customer x';
        IF @CustomerId IS NOT NULL SET @Where = N' x.CustomerID = @CustomerId';
        IF @Like IS NOT NULL SET @Search = N' AND (x.CustomerID LIKE @Like OR x.CustomerName LIKE @Like OR x.CustomerAddress LIKE @Like)';
        SET @Order = CASE @Sort
            WHEN N'customerid'      THEN N'x.CustomerID'
            WHEN N'customername'    THEN N'LEFT(x.CustomerName, 200)'
            WHEN N'totalsales'      THEN N'(SELECT ISNULL(SUM(ISNULL(b.BillAmount, 0) - ISNULL(b.SpecialDiscount, 0)), 0) FROM dbo.CF_BillEntry b WHERE b.CustomerID = x.CustomerID)'
            WHEN N'lastsalesdate'   THEN N'(SELECT MAX(b.BillDate) FROM dbo.CF_BillEntry b WHERE b.CustomerID = x.CustomerID)'
            WHEN N'lastpaymentdate' THEN N'(SELECT MAX(p.PaymentReceiveDate) FROM dbo.PaymentReceive p WHERE p.CustomerID = x.CustomerID)'
            WHEN N'due'             THEN N'(SELECT ISNULL(SUM(ISNULL(b.BillAmount, 0) - ISNULL(b.SpecialDiscount, 0)), 0) FROM dbo.CF_BillEntry b WHERE b.CustomerID = x.CustomerID)'
                                       + N' - (SELECT ISNULL(SUM(i.Amount), 0) FROM dbo.CF_BillEntry b INNER JOIN dbo.PaymentReceiveDetails i ON i.InvoiceNo = b.BillNo WHERE b.CustomerID = x.CustomerID)'
            ELSE N'' END;
        SET @Order = CASE WHEN @Order = N'' THEN N'x.CustomerID ASC' ELSE @Order + @Dir + N', x.CustomerID ASC' END;
    END
    ELSE
    BEGIN
        SET @From = N' FROM dbo.PaymentReceive x';
        IF @CustomerId IS NOT NULL SET @Where += N' AND x.CustomerID = @CustomerId';
        IF @DateFrom   IS NOT NULL SET @Where += N' AND x.PaymentReceiveDate >= @DateFrom';
        IF @DateTo     IS NOT NULL SET @Where += N' AND x.PaymentReceiveDate < DATEADD(DAY, 1, @DateTo)';
        IF @Like IS NOT NULL
        BEGIN
            INSERT INTO #Cust SELECT CustomerID FROM dbo.Sales_Customer WHERE CustomerName LIKE @Like;
            SET @Search = N' AND (x.PaymentReceiveID LIKE @Like OR x.MRNo LIKE @Like OR x.CustomerID IN (SELECT CustomerID FROM #Cust) OR x.AITChallanNo LIKE @Like'
                + N' OR EXISTS (SELECT 1 FROM dbo.PaymentReceiveDetails i WHERE i.PaymentReceiveID = x.PaymentReceiveID AND i.InvoiceNo LIKE @Like)'
                + N' OR EXISTS (SELECT 1 FROM dbo.Acc_VoucherEntry v WHERE v.Reference = x.PaymentReceiveID AND v.VoucherNo LIKE @Like)'
                + CASE WHEN @SearchDate IS NULL THEN N'' ELSE N' OR CAST(x.PaymentReceiveDate AS DATE) = @SearchDate' END + N')';
        END
        SET @Order = CASE @Sort
            WHEN N'paymentreceivedate' THEN N'x.PaymentReceiveDate'
            WHEN N'amount'             THEN N'x.Amount'
            WHEN N'customername'       THEN N'(SELECT TOP (1) LEFT(c.CustomerName, 200) FROM dbo.Sales_Customer c WHERE c.CustomerID = x.CustomerID)'
            WHEN N'paymentmodename'    THEN N'x.PaymentModeCode'
            ELSE N'' END;
        SET @Order = CASE WHEN @Order = N'' THEN N'x.AutoID' + @Dir ELSE @Order + @Dir + N', x.AutoID DESC' END;
    END

    DECLARE @Params NVARCHAR(500) = N'@CustomerId NVARCHAR(50), @DateFrom DATE, @DateTo DATE, @PaymentId NVARCHAR(50), @Like NVARCHAR(420), @SearchDate DATE, @Offset INT, @Fetch INT, @Cnt INT OUTPUT';

    /* ---------- counts ---------- */
    SET @Sql = N'SELECT @Cnt = COUNT(*)' + @From + N' WHERE' + @Where + N' OPTION (RECOMPILE);';
    EXEC sp_executesql @Sql, @Params, @CustomerId, @DateFrom, @DateTo, @PaymentId, @Like, @SearchDate, 0, 0, @Total OUTPUT;
    SET @Filtered = @Total;
    IF @Search <> N'' AND @Total > 0
    BEGIN
        SET @Sql = N'SELECT @Cnt = COUNT(*)' + @From + N' WHERE' + @Where + @Search + N' OPTION (RECOMPILE);';
        EXEC sp_executesql @Sql, @Params, @CustomerId, @DateFrom, @DateTo, @PaymentId, @Like, @SearchDate, 0, 0, @Filtered OUTPUT;
    END

    /* ---------- keys of the page only ---------- */
    IF @Filtered > 0
    BEGIN
        IF @PageSize < 0 BEGIN SET @PageNumber = 1; SET @PageSize = @Filtered; END
        ELSE IF CAST(@PageNumber - 1 AS BIGINT) * @PageSize >= @Filtered SET @PageNumber = (@Filtered - 1) / @PageSize + 1;
        SET @Offset = (@PageNumber - 1) * @PageSize;
        SET @Sql = N'INSERT INTO #Keys (' + CASE @Grid WHEN N'CUSTOMER' THEN N'CustomerID) SELECT x.CustomerID' ELSE N'Id) SELECT x.AutoID' END + @From + N' WHERE' + @Where + @Search
                 + N' ORDER BY ' + @Order + N' OFFSET @Offset ROWS FETCH NEXT @Fetch ROWS ONLY OPTION (RECOMPILE);';
        EXEC sp_executesql @Sql, @Params, @CustomerId, @DateFrom, @DateTo, @PaymentId, @Like, @SearchDate, @Offset, @PageSize, @Dummy OUTPUT;
    END

    SELECT @Total AS TotalCount, @Filtered AS FilteredCount;

    IF @Grid = N'CUSTOMER'
        SELECT c.CustomerID, c.CustomerName, c.CustomerAddress, ISNULL(b.Total, 0) AS TotalSales, ISNULL(b.Total, 0) - ISNULL(r.Received, 0) AS Due,
               ISNULL(p.Paid, 0) - ISNULL(q.Used, 0) AS Advance,
               lb.Amount AS LastSalesAmount, CONVERT(NVARCHAR(10), lb.BillDate, 103) AS LastSalesDate, lp.Amount AS LastPaymentAmount, CONVERT(NVARCHAR(10), lp.PaymentReceiveDate, 103) AS LastPaymentDate
        FROM #Keys k
        INNER JOIN dbo.Sales_Customer c ON c.CustomerID = k.CustomerID
        OUTER APPLY (SELECT SUM(ISNULL(i.BillAmount, 0) - ISNULL(i.SpecialDiscount, 0)) AS Total FROM dbo.CF_BillEntry i WHERE i.CustomerID = c.CustomerID) b
        OUTER APPLY (SELECT SUM(i.Amount) AS Received FROM dbo.CF_BillEntry o INNER JOIN dbo.PaymentReceiveDetails i ON i.InvoiceNo = o.BillNo WHERE o.CustomerID = c.CustomerID) r
        OUTER APPLY (SELECT SUM(i.Amount) AS Paid FROM dbo.PaymentReceive i WHERE i.CustomerID = c.CustomerID) p
        OUTER APPLY (SELECT SUM(i.Amount) AS Used FROM dbo.PaymentReceive o INNER JOIN dbo.PaymentReceiveDetails i ON i.PaymentReceiveID = o.PaymentReceiveID WHERE o.CustomerID = c.CustomerID) q
        OUTER APPLY (SELECT TOP (1) ISNULL(i.BillAmount, 0) - ISNULL(i.SpecialDiscount, 0) AS Amount, i.BillDate FROM dbo.CF_BillEntry i WHERE i.CustomerID = c.CustomerID ORDER BY i.BillDate DESC, i.TC DESC) lb
        OUTER APPLY (SELECT TOP (1) i.Amount, i.PaymentReceiveDate FROM dbo.PaymentReceive i WHERE i.CustomerID = c.CustomerID ORDER BY i.PaymentReceiveDate DESC, i.AutoID DESC) lp
        ORDER BY k.Seq;
    ELSE
        SELECT p.PaymentReceiveID, CONVERT(NVARCHAR(10), p.PaymentReceiveDate, 103) AS PaymentReceiveDate, p.CustomerID, c.CustomerName, p.Amount, ISNULL(p.BankFeeOnlineCharge, 0) AS BankCharge, ISNULL(p.AIT, 0) AS AIT,
               p.AITChallanNo, p.AITInvoiceNo, p.AITChallanUpload, m.PaymentModeName, COALESCE(d.Bills, NULLIF(p.AgainstBillList, N''), N'') AS BillList,
               COALESCE(NULLIF(LTRIM(RTRIM(ISNULL(e.FirstName, N'') + N' ' + ISNULL(e.LastName, N''))), N''), p.Receivedby) AS Receivedby,
               v.VoucherNo, ISNULL(v.Status, N'') AS Status
        FROM #Keys k
        INNER JOIN dbo.PaymentReceive p ON p.AutoID = k.Id
        OUTER APPLY (SELECT TOP (1) i.CustomerName FROM dbo.Sales_Customer i WHERE i.CustomerID = p.CustomerID) c
        OUTER APPLY (SELECT TOP (1) i.PaymentModeName FROM dbo.Sales_Def_PaymentMode i WHERE i.PaymentModeID = p.PaymentModeCode) m
        OUTER APPLY (SELECT TOP (1) i.FirstName, i.LastName FROM dbo.HRM_Employee i WHERE i.EmployeeID = p.Receivedby) e
        OUTER APPLY (SELECT STRING_AGG(CAST(i.InvoiceNo AS NVARCHAR(MAX)), N', ') AS Bills FROM dbo.PaymentReceiveDetails i WHERE i.PaymentReceiveID = p.PaymentReceiveID) d
        OUTER APPLY dbo.fn_Acc_SourceVoucher(N'PAYMENT', p.PaymentReceiveID) v
        ORDER BY k.Seq;
END
GO
