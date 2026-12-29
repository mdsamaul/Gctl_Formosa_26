/* usp_Acc_SaveVoucher
   Writes one balanced voucher (header and lines). Called by Bill Entry and Payment Receive inside their transaction.
   @VoucherCode empty = new voucher with the next number; otherwise the same voucher is rewritten and keeps its number.
   @LinesJson = [{"code":"","name":"","dr":0,"cr":0}] */
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE [dbo].[usp_Acc_SaveVoucher]
    @VoucherCode NVARCHAR(50) OUTPUT,
    @VoucherNo   NVARCHAR(50) OUTPUT,
    @TypeCode    NVARCHAR(50),              -- 1 BRV, 3 CRV, 5 JV
    @Period      NVARCHAR(50),
    @VoucherDate DATE,
    @Narration   NVARCHAR(MAX),
    @InvoiceNo   NVARCHAR(50),
    @Reference   NVARCHAR(50),
    @BranchCode  NVARCHAR(50),
    @CompanyCode NVARCHAR(50),
    @EmployeeID  NVARCHAR(50),
    @User        NVARCHAR(50),
    @LIP         NVARCHAR(50),
    @LMAC        NVARCHAR(50),
    @LinesJson   NVARCHAR(MAX)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @Now DATETIME = GETDATE(), @AutoId NUMERIC(18,0), @YYYY NCHAR(4) = CONVERT(NCHAR(4), YEAR(@VoucherDate)),
            @Prefix NVARCHAR(20), @Last NVARCHAR(50), @Lock INT, @Msg NVARCHAR(300), @Dr DECIMAL(18,2), @Cr DECIMAL(18,2), @Bad NVARCHAR(50);

    DECLARE @Line TABLE (RowNo INT PRIMARY KEY, AccCode NVARCHAR(50), AccName NVARCHAR(400), Dr DECIMAL(18,2), Cr DECIMAL(18,2));
    INSERT INTO @Line (RowNo, AccCode, AccName, Dr, Cr)
    SELECT CAST(j.[key] AS INT) + 1, JSON_VALUE(j.value, '$.code'), JSON_VALUE(j.value, '$.name'),
           CAST(JSON_VALUE(j.value, '$.dr') AS DECIMAL(18,2)), CAST(JSON_VALUE(j.value, '$.cr') AS DECIMAL(18,2))
    FROM OPENJSON(@LinesJson) j;

    /* last safety check: balanced, and every account exists */
    SELECT @Dr = SUM(Dr), @Cr = SUM(Cr) FROM @Line;
    IF @Dr IS NULL OR @Dr <= 0 OR @Dr <> @Cr THROW 50010, N'The voucher does not balance. Nothing was saved.', 1;
    SELECT TOP (1) @Bad = l.AccCode FROM @Line l WHERE NOT EXISTS (SELECT 1 FROM dbo.Acc_GeneralLedger g WHERE g.GeneralLedgerCodeNo = l.AccCode);
    IF @Bad IS NOT NULL
    BEGIN
        SET @Msg = N'Account ' + @Bad + N' is not in the Chart of Accounts.';
        THROW 50010, @Msg, 1;
    END

    IF NULLIF(@VoucherCode, N'') IS NULL
    BEGIN
        /* number format of each type as already used: JV_26_016657, BRV-2026-000001, CRV-2026-000001 */
        SELECT TOP (1) @Prefix = NULLIF(LTRIM(RTRIM(prefix)), N'') FROM dbo.Acc_VoucherType WHERE VoucherType_Code = @TypeCode ORDER BY autoId;
        SET @Prefix = COALESCE(@Prefix, CASE @TypeCode WHEN N'1' THEN N'BRV' WHEN N'3' THEN N'CRV' ELSE N'JV' END);
        SET @Prefix = CASE WHEN @TypeCode = N'5' THEN N'JV_' + RIGHT(@YYYY, 2) + N'_' ELSE @Prefix + N'-' + @YYYY + N'-' END;

        /* same lock name as the fund requisition screens: numbers are given one at a time */
        EXEC @Lock = sp_getapplock @Resource = N'OFR_VOUCHER_NUMBER', @LockMode = 'Exclusive', @LockOwner = 'Transaction', @LockTimeout = 15000;
        IF @Lock < 0 THROW 50010, N'The voucher number is in use. Try again.', 1;

        SELECT @Last = MAX(VoucherNo) FROM dbo.Acc_VoucherEntry WITH (UPDLOCK, HOLDLOCK)
        WHERE VoucherNo LIKE REPLACE(@Prefix, N'_', N'[_]') + N'[0-9][0-9][0-9][0-9][0-9][0-9]';
        SET @VoucherNo = @Prefix + RIGHT(N'000000' + CONVERT(NVARCHAR(10), ISNULL(CONVERT(INT, RIGHT(@Last, 6)), 0) + 1), 6);

        SET @Last = NULL;
        SELECT @Last = MAX(VoucherEntryCodeNo) FROM dbo.Acc_VoucherEntry WITH (UPDLOCK, HOLDLOCK)
        WHERE VoucherEntryCodeNo LIKE N'VCH-' + @YYYY + N'-[0-9][0-9][0-9][0-9][0-9][0-9]';
        SET @VoucherCode = N'VCH-' + @YYYY + N'-' + RIGHT(N'000000' + CONVERT(NVARCHAR(10), ISNULL(CONVERT(INT, RIGHT(@Last, 6)), 0) + 1), 6);

        INSERT INTO dbo.Acc_VoucherEntry
            (VoucherEntryCodeNo, CostCenterCodeNo, FinancialYear, PeriodCodeNo, VoucherType_Code, VoucherDate, VoucherNo, Narration,
             LUser, LDate, LIP, LMAC, CompanyCode, UserInfoEmployeeID, Main_CompanyCode, BranchCode, DivisionCode, InvoiceNo, Reference, IsApproved, IsActive)
        VALUES
            (@VoucherCode, N'', @YYYY, @Period, @TypeCode, @VoucherDate, @VoucherNo, @Narration,
             @User, @Now, @LIP, @LMAC, @CompanyCode, @EmployeeID, @CompanyCode, @BranchCode, N'', @InvoiceNo, @Reference, N'', N'Y');
        SET @AutoId = SCOPE_IDENTITY();
    END
    ELSE
    BEGIN
        SELECT @AutoId = autoId, @VoucherNo = VoucherNo FROM dbo.Acc_VoucherEntry WHERE VoucherEntryCodeNo = @VoucherCode;
        DELETE FROM dbo.Acc_VoucherEntryDetails WHERE VoucherEntryCodeNo = @VoucherCode;
        UPDATE dbo.Acc_VoucherEntry
        SET VoucherType_Code = @TypeCode, VoucherDate = @VoucherDate, FinancialYear = @YYYY, PeriodCodeNo = @Period, Narration = @Narration,
            InvoiceNo = @InvoiceNo, Reference = @Reference, IsApproved = N'', ApprovedBy = NULL, ApprovedDate = NULL, IsActive = N'Y', ModifyDate = @Now
        WHERE autoId = @AutoId;
    END

    INSERT INTO dbo.Acc_VoucherEntryDetails
        (VoucherEntryDetailsCodeNo, VoucherEntryCodeNo, AccCode, TrType, Description, DebitAmount, CreditAmount,
         ChequeNo, ChequeDate, BankName, Branch, LUser, LDate, LIP, LMAC, VoucherEntryAutoID, IsActive)
    SELECT @VoucherCode + N'-' + RIGHT(N'000' + CONVERT(NVARCHAR(5), RowNo), 3), @VoucherCode, AccCode, CASE WHEN Dr > 0 THEN N'Dr' ELSE N'Cr' END,
           LEFT(AccName, 200), Dr, Cr, N'', '19000101', N'', N'', @User, @Now, @LIP, @LMAC, @AutoId, N'Y'
    FROM @Line ORDER BY RowNo;
END
GO
