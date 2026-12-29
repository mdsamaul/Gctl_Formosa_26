/* =====================================================================================
   usp_JobBill_GetGrid
   One procedure for both grids of Bill Entry, with paging, search, filter and sorting in SQL.
     @Grid = 'JOBS'   jobs without a bill (top grid)
             'BILLS'  bills with amount, due, JV number and voucher status (bottom grid)
   Result set 1: TotalCount, FilteredCount   2: rows of the requested page
   Safe to run multiple times.
   ===================================================================================== */
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE [dbo].[usp_JobBill_GetGrid]
    @Grid       NVARCHAR(10),
    @PageNumber INT           = 1,
    @PageSize   INT           = 10,
    @SearchTerm NVARCHAR(200) = NULL,
    @SortColumn NVARCHAR(50)  = NULL,
    @SortOrder  NVARCHAR(4)   = N'desc',
    @CustomerId NVARCHAR(50)  = NULL,
    @ModeId     NVARCHAR(50)  = NULL,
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

    CREATE TABLE #Keys (Seq INT IDENTITY(1,1) PRIMARY KEY, Id NUMERIC(18,0) NOT NULL);
    CREATE TABLE #Cust (CustomerID NVARCHAR(50) COLLATE DATABASE_DEFAULT PRIMARY KEY);
    CREATE TABLE #VBill (BillNo NVARCHAR(50) COLLATE DATABASE_DEFAULT PRIMARY KEY);
    SET @ModeId = NULLIF(LTRIM(RTRIM(@ModeId)), N'');

    IF @Grid = N'BILLS' SET @From = N' FROM dbo.CF_BillEntry x';
    ELSE
    BEGIN
        SET @From = N' FROM dbo.Sep_Documentation x';
        SET @Where = N' NOT EXISTS (SELECT 1 FROM dbo.CF_BillEntry b WHERE b.JobNo = x.JobNo)';
    END

    /* ---------- filters ---------- */
    IF @CustomerId IS NOT NULL SET @Where += N' AND x.CustomerID = @CustomerId';
    IF @ModeId     IS NOT NULL SET @Where += N' AND x.ExpenseTypeID = @ModeId';
    IF @DateFrom   IS NOT NULL SET @Where += CASE WHEN @Grid = N'BILLS' THEN N' AND x.BillDate >= @DateFrom' ELSE N' AND x.[Date] >= @DateFrom' END;
    IF @DateTo     IS NOT NULL SET @Where += CASE WHEN @Grid = N'BILLS' THEN N' AND x.BillDate < DATEADD(DAY, 1, @DateTo)' ELSE N' AND x.[Date] < DATEADD(DAY, 1, @DateTo)' END;

    /* ---------- search ---------- */
    IF @SearchTerm IS NOT NULL
    BEGIN
        SET @Like = N'%' + REPLACE(REPLACE(REPLACE(@SearchTerm, N'[', N'[[]'), N'%', N'[%]'), N'_', N'[_]') + N'%';
        SET @SearchDate = COALESCE(TRY_CONVERT(DATE, @SearchTerm, 103), TRY_CONVERT(DATE, @SearchTerm, 23));
        INSERT INTO #Cust SELECT CustomerID FROM dbo.Sales_Customer WHERE CustomerName LIKE @Like;
        IF @Grid = N'BILLS' AND @SearchTerm LIKE N'JV%'
            INSERT INTO #VBill SELECT DISTINCT TOP (5000) v.InvoiceNo FROM dbo.Acc_VoucherEntry v WHERE v.VoucherNo LIKE SUBSTRING(@Like, 2, 420) AND v.InvoiceNo > N'';

        SET @Search = N' AND (x.JobNo LIKE @Like OR x.BENo LIKE @Like OR x.CustomerID IN (SELECT CustomerID FROM #Cust)'
            + N' OR x.ExpenseTypeID IN (SELECT t.ExpenseTypeID FROM dbo.CF_Def_ExpenseType t WHERE t.ExpenseType LIKE @Like)'
            + CASE WHEN @Grid = N'BILLS'
                   THEN N' OR x.BillNo LIKE @Like OR x.BillNo IN (SELECT BillNo FROM #VBill) OR EXISTS (SELECT 1 FROM dbo.Sep_Documentation d WHERE d.JobNo = x.JobNo AND d.HAWB LIKE @Like)'
                      + CASE WHEN @SearchDate IS NULL THEN N'' ELSE N' OR CAST(x.BillDate AS DATE) = @SearchDate' END
                   ELSE N' OR x.InvoiceNo LIKE @Like' + CASE WHEN @SearchDate IS NULL THEN N'' ELSE N' OR CAST(x.[Date] AS DATE) = @SearchDate OR CAST(x.DocReceivedDate AS DATE) = @SearchDate' END
              END + N')';
    END

    /* ---------- sort: white list only ---------- */
    SET @Order = CASE
        WHEN @Sort = N'jobno' THEN N'x.JobNo'
        WHEN @Sort = N'beno'  THEN N'x.BENo'
        WHEN @Sort IN (N'customername', N'customer') THEN N'(SELECT TOP (1) LEFT(c.CustomerName, 200) FROM dbo.Sales_Customer c WHERE c.CustomerID = x.CustomerID)'
        WHEN @Sort = N'shipmentmode' THEN N'(SELECT TOP (1) t.ExpenseType FROM dbo.CF_Def_ExpenseType t WHERE t.ExpenseTypeID = x.ExpenseTypeID)'
        WHEN @Grid = N'JOBS'  AND @Sort = N'jobdate'         THEN N'x.[Date]'
        WHEN @Grid = N'JOBS'  AND @Sort = N'docreceiveddate' THEN N'x.DocReceivedDate'
        WHEN @Grid = N'JOBS'  AND @Sort = N'invoice'         THEN N'x.InvoiceNo'
        WHEN @Grid = N'BILLS' AND @Sort = N'billdate'        THEN N'x.BillDate'
        WHEN @Grid = N'BILLS' AND @Sort = N'netamount'       THEN N'ISNULL(x.BillAmount, 0) - ISNULL(x.SpecialDiscount, 0)'
        ELSE N'' END;
    SET @Order = CASE WHEN @Order = N'' THEN N'x.TC' + @Dir ELSE @Order + @Dir + N', x.TC DESC' END;

    DECLARE @Params NVARCHAR(500) = N'@CustomerId NVARCHAR(50), @ModeId NVARCHAR(50), @DateFrom DATE, @DateTo DATE, @Like NVARCHAR(420), @SearchDate DATE, @Offset INT, @Fetch INT, @Cnt INT OUTPUT';

    /* ---------- counts ---------- */
    SET @Sql = N'SELECT @Cnt = COUNT(*)' + @From + N' WHERE' + @Where + N' OPTION (RECOMPILE);';
    EXEC sp_executesql @Sql, @Params, @CustomerId, @ModeId, @DateFrom, @DateTo, @Like, @SearchDate, 0, 0, @Total OUTPUT;
    SET @Filtered = @Total;
    IF @Search <> N'' AND @Total > 0
    BEGIN
        SET @Sql = N'SELECT @Cnt = COUNT(*)' + @From + N' WHERE' + @Where + @Search + N' OPTION (RECOMPILE);';
        EXEC sp_executesql @Sql, @Params, @CustomerId, @ModeId, @DateFrom, @DateTo, @Like, @SearchDate, 0, 0, @Filtered OUTPUT;
    END

    /* ---------- keys of the page only ---------- */
    IF @Filtered > 0
    BEGIN
        IF @PageSize < 0 BEGIN SET @PageNumber = 1; SET @PageSize = @Filtered; END
        ELSE IF CAST(@PageNumber - 1 AS BIGINT) * @PageSize >= @Filtered SET @PageNumber = (@Filtered - 1) / @PageSize + 1;
        SET @Offset = (@PageNumber - 1) * @PageSize;
        SET @Sql = N'INSERT INTO #Keys (Id) SELECT x.TC' + @From + N' WHERE' + @Where + @Search
                 + N' ORDER BY ' + @Order + N' OFFSET @Offset ROWS FETCH NEXT @Fetch ROWS ONLY OPTION (RECOMPILE);';
        EXEC sp_executesql @Sql, @Params, @CustomerId, @ModeId, @DateFrom, @DateTo, @Like, @SearchDate, @Offset, @PageSize, @Dummy OUTPUT;
    END

    SELECT @Total AS TotalCount, @Filtered AS FilteredCount;

    IF @Grid = N'BILLS'
        SELECT b.TC, b.BillNo, b.BillDate, b.JobNo, t.ExpenseType AS ShipmentMode, COALESCE(c.CustomerName, b.CustomerID) AS Customer,
               COALESCE(b.DeliveryDate, d.DateofClearence) AS DeliveryDate, d.HAWB, COALESCE(NULLIF(b.BENo, N''), d.BENo) AS BENo, COALESCE(b.InvoiceValue, d.InvoiceValue) AS InvoiceValue,
               a.Net AS NetAmount, r.Received, a.Net - r.Received AS Due,
               v.VoucherNo, ISNULL(v.Status, N'') AS VoucherStatus
        FROM #Keys k
        INNER JOIN dbo.CF_BillEntry b ON b.TC = k.Id
        CROSS APPLY (SELECT ISNULL(b.BillAmount, 0) - ISNULL(b.SpecialDiscount, 0) AS Net) a
        OUTER APPLY (SELECT TOP (1) i.CustomerName FROM dbo.Sales_Customer i WHERE i.CustomerID = b.CustomerID) c
        OUTER APPLY (SELECT TOP (1) i.ExpenseType FROM dbo.CF_Def_ExpenseType i WHERE i.ExpenseTypeID = b.ExpenseTypeID) t
        OUTER APPLY (SELECT TOP (1) i.HAWB, i.BENo, i.DateofClearence, i.InvoiceValue FROM dbo.Sep_Documentation i WHERE i.JobNo = b.JobNo) d
        OUTER APPLY (SELECT ISNULL(SUM(i.Amount), 0) AS Received FROM dbo.PaymentReceiveDetails i WHERE i.InvoiceNo = b.BillNo) r
        OUTER APPLY dbo.fn_Acc_SourceVoucher(N'BILL', b.BillNo) v
        ORDER BY k.Seq;
    ELSE
        SELECT CAST(d.TC AS INT) AS Id, d.JobNo, d.[Date] AS JobDate, t.ExpenseType AS ShipmentMode, c.CustomerName, COALESCE(c.CustomerAddress, d.CustomerAddress) AS CustomerAddress,
               d.DocReceivedDate, d.InvoiceNo AS Invoice, d.BENo AS Beno
        FROM #Keys k
        INNER JOIN dbo.Sep_Documentation d ON d.TC = k.Id
        OUTER APPLY (SELECT TOP (1) i.CustomerName, i.CustomerAddress FROM dbo.Sales_Customer i WHERE i.CustomerID = d.CustomerID) c
        OUTER APPLY (SELECT TOP (1) i.ExpenseType FROM dbo.CF_Def_ExpenseType i WHERE i.ExpenseTypeID = d.ExpenseTypeID) t
        ORDER BY k.Seq;
END
GO
