/* =====================================================================================
   usp_OFR_GetGrid
   One pagination procedure for every grid of both interfaces.
     @Screen = 'APPROVAL' | 'ADJUST'
     @Grid   = 'PENDING'  (top grid)  | 'APPROVED' (bottom grid, with its journal voucher)
   Result set 1: TotalCount (filters only), FilteredCount (filters + search)
   Result set 2: the rows of the requested page
   How it stays fast on big tables: only the keys of the page are searched, sorted and paged;
   names and vouchers are joined afterwards for those few rows. @PageSize = -1 returns all.
   Safe to run multiple times.
   ===================================================================================== */
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE [dbo].[usp_OFR_GetGrid]
    @Screen        NVARCHAR(10),
    @Grid          NVARCHAR(10),
    @PageNumber    INT           = 1,
    @PageSize      INT           = 10,
    @SearchTerm    NVARCHAR(200) = NULL,
    @SortColumn    NVARCHAR(50)  = NULL,
    @SortOrder     NVARCHAR(4)   = N'desc',
    @CustomerIds   NVARCHAR(MAX) = NULL,   -- comma separated
    @ModeIds       NVARCHAR(MAX) = NULL,
    @BranchIds     NVARCHAR(MAX) = NULL,
    @PortIds       NVARCHAR(MAX) = NULL,
    @JobStatuses   NVARCHAR(MAX) = NULL,
    @DateFrom      DATE          = NULL,
    @DateTo        DATE          = NULL,
    @OFRNo         NVARCHAR(50)  = NULL    -- edit mode: only this requisition
AS
BEGIN
    SET NOCOUNT ON;

    SET @SearchTerm  = NULLIF(LTRIM(RTRIM(@SearchTerm)), N'');
    SET @OFRNo       = NULLIF(LTRIM(RTRIM(@OFRNo)), N'');
    SET @CustomerIds = NULLIF(LTRIM(RTRIM(@CustomerIds)), N'');
    SET @ModeIds     = NULLIF(LTRIM(RTRIM(@ModeIds)), N'');
    SET @BranchIds   = NULLIF(LTRIM(RTRIM(@BranchIds)), N'');
    SET @PortIds     = NULLIF(LTRIM(RTRIM(@PortIds)), N'');
    SET @JobStatuses = NULLIF(LTRIM(RTRIM(@JobStatuses)), N'');
    IF ISNULL(@PageNumber, 0) < 1 SET @PageNumber = 1;
    IF @PageSize IS NULL OR @PageSize = 0 SET @PageSize = 10;

    DECLARE @IsAdjust BIT = CASE WHEN @Screen = N'ADJUST' THEN 1 ELSE 0 END,
            @Where NVARCHAR(MAX), @Search NVARCHAR(MAX) = N'', @Join NVARCHAR(MAX) = N'', @Order NVARCHAR(400),
            @Dir NVARCHAR(5) = CASE WHEN LOWER(@SortOrder) = N'asc' THEN N' ASC' ELSE N' DESC' END,
            @Sql NVARCHAR(MAX), @Total INT = 0, @Filtered INT = 0,
            @Like NVARCHAR(420), @SearchDate DATE;

    CREATE TABLE #Keys (Seq INT IDENTITY(1,1) PRIMARY KEY, TC NUMERIC(18,0) NOT NULL);
    CREATE TABLE #Cust (CustomerID NVARCHAR(50) COLLATE DATABASE_DEFAULT PRIMARY KEY);
    CREATE TABLE #Mode (ExpenseTypeID NVARCHAR(50) COLLATE DATABASE_DEFAULT PRIMARY KEY);
    CREATE TABLE #VJob (JobNo NVARCHAR(50) COLLATE DATABASE_DEFAULT PRIMARY KEY);

    /* ---------- status of the screen and grid ---------- */
    SET @Where =
        CASE WHEN @OFRNo IS NOT NULL THEN N' e.OFRNo = @OFRNo'
             WHEN @Grid = N'APPROVED' AND @IsAdjust = 0 THEN N' e.ApprovedUser > N'''''
             WHEN @Grid = N'APPROVED'                   THEN N' e.BillAdjustApprovalUser > N'''''
             WHEN @IsAdjust = 0 THEN N' (e.ApprovedUser IS NULL OR e.ApprovedUser = N'''')'
             ELSE N' (e.BillAdjustApprovalUser IS NULL OR e.BillAdjustApprovalUser = N'''')'
                + N' AND EXISTS (SELECT 1 FROM dbo.CF_OperationalFundRequisitionDetails x WHERE x.JobNo = e.JobNo AND x.AdjustUser IS NOT NULL AND x.AdjustUser <> N'''')'
        END;

    /* ---------- filters: only the ones in use are added ---------- */
    IF @OFRNo IS NULL
    BEGIN
        IF @CustomerIds IS NOT NULL SET @Where += N' AND d.CustomerID IN (SELECT LTRIM(RTRIM(value)) FROM STRING_SPLIT(@CustomerIds, N'',''))';
        IF @ModeIds     IS NOT NULL SET @Where += N' AND d.ExpenseTypeID IN (SELECT LTRIM(RTRIM(value)) FROM STRING_SPLIT(@ModeIds, N'',''))';
        IF @BranchIds   IS NOT NULL SET @Where += N' AND d.CompanyCode IN (SELECT LTRIM(RTRIM(value)) FROM STRING_SPLIT(@BranchIds, N'',''))';
        IF @PortIds     IS NOT NULL SET @Where += N' AND d.PortNameId IN (SELECT LTRIM(RTRIM(value)) FROM STRING_SPLIT(@PortIds, N'',''))';
        IF @JobStatuses IS NOT NULL SET @Where += N' AND d.ShipmentStatus IN (SELECT LTRIM(RTRIM(value)) FROM STRING_SPLIT(@JobStatuses, N'',''))';
        IF @DateFrom    IS NOT NULL SET @Where += N' AND d.[Date] >= @DateFrom';
        IF @DateTo      IS NOT NULL SET @Where += N' AND d.[Date] < DATEADD(DAY, 1, @DateTo)';
    END

    /* ---------- search ---------- */
    IF @SearchTerm IS NOT NULL AND @OFRNo IS NULL
    BEGIN
        SET @Like = N'%' + REPLACE(REPLACE(REPLACE(@SearchTerm, N'[', N'[[]'), N'%', N'[%]'), N'_', N'[_]') + N'%';
        SET @SearchDate = COALESCE(TRY_CONVERT(DATE, @SearchTerm, 103), TRY_CONVERT(DATE, @SearchTerm, 23));

        /* small tables are searched once instead of once per requisition */
        INSERT INTO #Cust SELECT CustomerID FROM dbo.Sales_Customer WHERE CustomerName LIKE @Like OR CustomerAddress LIKE @Like;
        INSERT INTO #Mode SELECT ExpenseTypeID FROM dbo.CF_Def_ExpenseType WHERE ExpenseType LIKE @Like;
        IF @Grid = N'APPROVED' AND @SearchTerm LIKE N'JV%'
            INSERT INTO #VJob SELECT DISTINCT TOP (5000) v.InvoiceNo FROM dbo.Acc_VoucherEntry v
            WHERE v.VoucherNo LIKE SUBSTRING(@Like, 2, 420) AND v.InvoiceNo IS NOT NULL AND v.InvoiceNo <> N'';

        SET @Search = N' AND (e.JobNo LIKE @Like OR d.CustomerID IN (SELECT CustomerID FROM #Cust) OR e.ExpenseTypeID IN (SELECT ExpenseTypeID FROM #Mode)'
            + CASE WHEN @Grid = N'APPROVED'
                   THEN N' OR e.OFRNo LIKE @Like OR e.JobNo IN (SELECT JobNo FROM #VJob)'
                      + CASE WHEN @SearchDate IS NULL THEN N'' ELSE N' OR CAST(e.OFRDate AS DATE) = @SearchDate' END
                   ELSE N' OR d.InvoiceNo LIKE @Like OR d.BENo LIKE @Like'
                      + CASE WHEN @SearchDate IS NULL THEN N'' ELSE N' OR CAST(d.[Date] AS DATE) = @SearchDate OR CAST(d.DocReceivedDate AS DATE) = @SearchDate' END
              END + N')';
    END

    /* ---------- sort: white list only ---------- */
    IF LOWER(@SortColumn) IN (N'customername', N'customeraddress', N'billingaddress')
        SET @Join = N' LEFT JOIN dbo.Sales_Customer c ON c.CustomerID = d.CustomerID';
    ELSE IF LOWER(@SortColumn) = N'shipmentmode'
        SET @Join = N' LEFT JOIN dbo.CF_Def_ExpenseType t ON t.ExpenseTypeID = e.ExpenseTypeID';

    SET @Order = CASE LOWER(ISNULL(@SortColumn, N''))
            WHEN N'jobno'           THEN N'e.JobNo'
            WHEN N'jobdate'         THEN N'd.[Date]'
            WHEN N'docreceiveddate' THEN N'd.DocReceivedDate'
            WHEN N'invoice'         THEN N'd.InvoiceNo'
            WHEN N'beno'            THEN N'd.BENo'
            WHEN N'ofrno'           THEN N'e.OFRNo'
            WHEN N'ofrdate'         THEN N'e.OFRDate'
            WHEN N'customername'    THEN N'LEFT(c.CustomerName, 200)'
            WHEN N'customeraddress' THEN N'c.CustomerAddress'
            WHEN N'billingaddress'  THEN N'c.CustomerAddress'
            WHEN N'shipmentmode'    THEN N't.ExpenseType'
            ELSE N'' END;
    SET @Order = CASE WHEN @Order = N'' THEN N'' ELSE @Order + @Dir + N', ' END + N'e.TC' + CASE WHEN @Order = N'' THEN @Dir ELSE N' DESC' END;

    DECLARE @Params NVARCHAR(MAX) = N'@OFRNo NVARCHAR(50), @CustomerIds NVARCHAR(MAX), @ModeIds NVARCHAR(MAX), @BranchIds NVARCHAR(MAX),
        @PortIds NVARCHAR(MAX), @JobStatuses NVARCHAR(MAX), @DateFrom DATE, @DateTo DATE, @Like NVARCHAR(420), @SearchDate DATE,
        @Offset INT, @Fetch INT, @Cnt INT OUTPUT';
    DECLARE @From NVARCHAR(400) = N' FROM dbo.CF_OperationalFundRequisitionEntry e INNER JOIN dbo.Sep_Documentation d ON d.JobNo = e.JobNo';

    /* ---------- counts ---------- */
    SET @Sql = N'SELECT @Cnt = COUNT(*)' + @From + N' WHERE' + @Where + N' OPTION (RECOMPILE);';
    EXEC sp_executesql @Sql, @Params, @OFRNo, @CustomerIds, @ModeIds, @BranchIds, @PortIds, @JobStatuses, @DateFrom, @DateTo, @Like, @SearchDate, 0, 0, @Total OUTPUT;

    SET @Filtered = @Total;
    IF @Search <> N'' AND @Total > 0
    BEGIN
        SET @Sql = N'SELECT @Cnt = COUNT(*)' + @From + N' WHERE' + @Where + @Search + N' OPTION (RECOMPILE);';
        EXEC sp_executesql @Sql, @Params, @OFRNo, @CustomerIds, @ModeIds, @BranchIds, @PortIds, @JobStatuses, @DateFrom, @DateTo, @Like, @SearchDate, 0, 0, @Filtered OUTPUT;
    END

    /* ---------- keys of the page ---------- */
    IF @Filtered > 0
    BEGIN
        IF @PageSize < 0 BEGIN SET @PageNumber = 1; SET @PageSize = @Filtered; END
        ELSE IF CAST(@PageNumber - 1 AS BIGINT) * @PageSize >= @Filtered SET @PageNumber = (@Filtered - 1) / @PageSize + 1;

        DECLARE @Offset INT = (@PageNumber - 1) * @PageSize, @Dummy INT;
        SET @Sql = N'INSERT INTO #Keys (TC) SELECT e.TC' + @From + @Join + N' WHERE' + @Where + @Search
                 + N' ORDER BY ' + @Order + N' OFFSET @Offset ROWS FETCH NEXT @Fetch ROWS ONLY OPTION (RECOMPILE);';
        EXEC sp_executesql @Sql, @Params, @OFRNo, @CustomerIds, @ModeIds, @BranchIds, @PortIds, @JobStatuses, @DateFrom, @DateTo, @Like, @SearchDate, @Offset, @PageSize, @Dummy OUTPUT;
    END

    SELECT @Total AS TotalCount, @Filtered AS FilteredCount;

    /* ---------- the page ---------- */
    IF @Grid = N'APPROVED'
        SELECT e.TC, e.OFRNo, e.OFRDate, e.JobNo, d.CustomerID, c.CustomerName, c.CustomerAddress AS BillingAddress,
               e.ExpenseTypeID AS ShipmentModeID, t.ExpenseType AS ShipmentMode,
               v.VoucherEntryCodeNo, v.VoucherNo, v.VoucherDate, s.TotalDebit AS VoucherAmount,
               CASE WHEN v.VoucherNo IS NULL THEN N'' WHEN v.IsApproved = N'Y' THEN N'Approved' ELSE N'Pending' END AS VoucherStatus
        FROM #Keys k
        INNER JOIN dbo.CF_OperationalFundRequisitionEntry e ON e.TC = k.TC
        INNER JOIN dbo.Sep_Documentation d ON d.JobNo = e.JobNo
        LEFT JOIN dbo.Sales_Customer c ON c.CustomerID = d.CustomerID
        LEFT JOIN dbo.CF_Def_ExpenseType t ON t.ExpenseTypeID = e.ExpenseTypeID
        OUTER APPLY dbo.fn_OFR_Voucher(e.JobNo, @IsAdjust) v
        OUTER APPLY (SELECT SUM(x.DebitAmount) AS TotalDebit FROM dbo.Acc_VoucherEntryDetails x
                     WHERE x.VoucherEntryCodeNo = v.VoucherEntryCodeNo) s
        ORDER BY k.Seq;
    ELSE
        SELECT e.TC, e.JobNo, e.OFRNo, d.[Date] AS JobDate, d.DocReceivedDate, d.CustomerID, c.CustomerName, c.CustomerAddress,
               d.InvoiceNo AS Invoice, d.BENo, d.ExpenseTypeID AS ShipmentModeID, t.ExpenseType AS ShipmentMode,
               d.CompanyCode AS BranchID, d.PortNameId AS PortID, d.ShipmentStatus AS JobStatus
        FROM #Keys k
        INNER JOIN dbo.CF_OperationalFundRequisitionEntry e ON e.TC = k.TC
        INNER JOIN dbo.Sep_Documentation d ON d.JobNo = e.JobNo
        LEFT JOIN dbo.Sales_Customer c ON c.CustomerID = d.CustomerID
        LEFT JOIN dbo.CF_Def_ExpenseType t ON t.ExpenseTypeID = e.ExpenseTypeID
        ORDER BY k.Seq;
END
GO
