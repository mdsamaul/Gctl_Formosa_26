/* =====================================================================================
   usp_JobBill_SaveAndPost   (Bill Entry)
   One procedure for preview, save and delete, with the sales journal voucher and narration.
     @Action = 'PREVIEW'  returns the journal, saves nothing
               'SAVE'     saves the bill and posts the voucher together; either both or nothing
               'DELETE'   deletes the bills in @BillNosJson with their sales vouchers
   Journal
     Dr  Trade Receivable - customer    bill amount less special discount
     Dr  Special Discount               special discount, when there is one
     Cr  C&F revenue of shipment mode   bill amount
   Messages for the user are raised as error 50010.
   Safe to run multiple times.
   ===================================================================================== */
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE [dbo].[usp_JobBill_SaveAndPost]
    @Action      NVARCHAR(10),
    @BillJson    NVARCHAR(MAX) = NULL,
    @BillNosJson NVARCHAR(MAX) = NULL,      -- ["bill","bill"]
    @UserName    NVARCHAR(50)  = NULL,
    @EmployeeID  NVARCHAR(50)  = NULL,
    @CompanyCode NVARCHAR(50)  = NULL,
    @LIP         NVARCHAR(50)  = NULL,
    @LMAC        NVARCHAR(50)  = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @Err NVARCHAR(500), @Now DATETIME = GETDATE(), @Lock INT, @Res NVARCHAR(255), @Money NVARCHAR(40);
    SET @UserName    = ISNULL(NULLIF(@UserName, N''), N'System');
    SET @EmployeeID  = ISNULL(NULLIF(@EmployeeID, N''), @UserName);
    SET @CompanyCode = ISNULL(NULLIF(@CompanyCode, N''), N'001');
    SET @LIP = ISNULL(@LIP, N''); SET @LMAC = ISNULL(@LMAC, N'');

    /* ================================= DELETE ================================= */
    IF @Action = N'DELETE'
    BEGIN
        DECLARE @Del TABLE (BillNo NVARCHAR(50) PRIMARY KEY, VCode NVARCHAR(50), VNo NVARCHAR(50), VStatus NVARCHAR(20));
        BEGIN TRY
            BEGIN TRANSACTION;

            INSERT INTO @Del (BillNo, VCode, VNo, VStatus)
            SELECT b.BillNo, v.VoucherEntryCodeNo, v.VoucherNo, v.Status
            FROM (SELECT DISTINCT i.BillNo FROM dbo.CF_BillEntry i WITH (UPDLOCK, HOLDLOCK) WHERE i.BillNo IN (SELECT [value] FROM OPENJSON(@BillNosJson))) b
            OUTER APPLY dbo.fn_Acc_SourceVoucher(N'BILL', b.BillNo) v;

            IF NOT EXISTS (SELECT 1 FROM @Del) SET @Err = N'Select at least one bill to delete.';
            IF @Err IS NULL
                SELECT TOP (1) @Err = N'Bill ' + d.BillNo + N' cannot be deleted. Payment ' + p.PaymentReceiveID + N' is received against it. Delete or change that payment first.'
                FROM @Del d INNER JOIN dbo.PaymentReceiveDetails p ON p.InvoiceNo = d.BillNo AND p.Amount <> 0;
            IF @Err IS NULL
                SELECT TOP (1) @Err = N'Bill ' + BillNo + N' cannot be deleted. Voucher ' + VNo + N' is already approved in accounts.' FROM @Del WHERE VStatus = N'Approved';
            IF @Err IS NULL
                SELECT TOP (1) @Err = N'Bill ' + d.BillNo + N' cannot be deleted. It has a bill adjustment.'
                FROM @Del d WHERE EXISTS (SELECT 1 FROM dbo.CF_BillAdjustmentEntry a WHERE a.BillNo = d.BillNo);
            IF @Err IS NOT NULL THROW 50010, @Err, 1;

            /* keep a copy in DeleteHistory, as before */
            DECLARE @H TABLE (Seq INT IDENTITY(1,1), TableName NVARCHAR(100), KeyNo NVARCHAR(50), Data NVARCHAR(MAX));
            INSERT INTO @H (TableName, KeyNo, Data)
            SELECT N'CF_BillEntry', d.BillNo, (SELECT * FROM dbo.CF_BillEntry b WHERE b.BillNo = d.BillNo FOR JSON PATH) FROM @Del d;
            INSERT INTO @H (TableName, KeyNo, Data)
            SELECT N'CF_BillEntryDetails', d.BillNo, (SELECT * FROM dbo.CF_BillEntryDetails b WHERE b.BillNo = d.BillNo FOR JSON PATH) FROM @Del d;
            INSERT INTO @H (TableName, KeyNo, Data)
            SELECT N'CF_BillEntryDetails_CHCHead', d.BillNo, (SELECT * FROM dbo.CF_BillEntryDetails_CHCHead b WHERE b.BillNo = d.BillNo FOR JSON PATH) FROM @Del d;
            INSERT INTO @H (TableName, KeyNo, Data)
            SELECT N'Acc_VoucherEntry', d.VNo, (SELECT * FROM dbo.Acc_VoucherEntry b WHERE b.VoucherEntryCodeNo = d.VCode FOR JSON PATH) FROM @Del d WHERE d.VCode IS NOT NULL;
            INSERT INTO @H (TableName, KeyNo, Data)
            SELECT N'Acc_VoucherEntryDetails', d.VNo, (SELECT * FROM dbo.Acc_VoucherEntryDetails b WHERE b.VoucherEntryCodeNo = d.VCode FOR JSON PATH) FROM @Del d WHERE d.VCode IS NOT NULL;

            DECLARE @Dhid NUMERIC(18,0) = (SELECT ISNULL(MAX(DHID), 0) FROM dbo.DeleteHistory);
            INSERT INTO dbo.DeleteHistory (DHID, TableName, LUser, LDate, LIP, LMAC, CompanyCode, UserInfoEmployeeID, Field1, Field2)
            SELECT @Dhid + Seq, TableName, @UserName, @Now, @LIP, @LMAC, @CompanyCode, @EmployeeID, KeyNo, Data FROM @H WHERE Data IS NOT NULL;

            DELETE FROM dbo.Acc_VoucherInvoicePaymentReceived WHERE VoucherNo IN (SELECT VNo FROM @Del);
            DELETE FROM dbo.Acc_VoucherEntryDetails WHERE VoucherEntryCodeNo IN (SELECT VCode FROM @Del);
            DELETE FROM dbo.Acc_VoucherEntry WHERE VoucherEntryCodeNo IN (SELECT VCode FROM @Del);
            DELETE FROM dbo.CF_BillEntryDetails WHERE BillNo IN (SELECT BillNo FROM @Del);
            DELETE FROM dbo.CF_BillEntryDetails_CHCHead WHERE BillNo IN (SELECT BillNo FROM @Del);
            DELETE FROM dbo.CF_BillEntry WHERE BillNo IN (SELECT BillNo FROM @Del);

            COMMIT TRANSACTION;
        END TRY
        BEGIN CATCH
            IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
            THROW;
        END CATCH
        SELECT CAST(1 AS BIT) AS Success, CONVERT(NVARCHAR(10), COUNT(*)) + CASE WHEN COUNT(*) = 1 THEN N' bill' ELSE N' bills' END + N' deleted with the sales voucher.' AS Message FROM @Del;
        RETURN;
    END

    /* ============================= PREVIEW and SAVE ============================= */
    DECLARE @BillNo NVARCHAR(50), @BillDate DATE, @JobNo NVARCHAR(50), @CustomerID NVARCHAR(50), @ModeID NVARCHAR(50), @Destination NVARCHAR(MAX), @Remarks NVARCHAR(MAX),
            @AgComm DECIMAL(18,2), @OnInv DECIMAL(18,2), @Amount DECIMAL(18,2), @Discount DECIMAL(18,2), @LCValue DECIMAL(18,2), @LCCur NVARCHAR(50),
            @InvValue DECIMAL(18,2), @InvCur NVARCHAR(50), @AssRate DECIMAL(18,2), @AssValue DECIMAL(18,2);

    SELECT @BillNo = NULLIF(LTRIM(RTRIM(j.billNo)), N''), @BillDate = j.billDate, @JobNo = LTRIM(RTRIM(j.jobNo)), @CustomerID = NULLIF(LTRIM(RTRIM(j.customerId)), N''),
           @ModeID = NULLIF(LTRIM(RTRIM(j.shipmentModeId)), N''), @Destination = j.destinationId, @Remarks = j.remarks, @AgComm = j.agComm, @OnInv = j.onInvVal,
           @Amount = j.amount, @Discount = ISNULL(j.specialDiscount, 0), @LCValue = j.lcValue, @LCCur = NULLIF(j.lcValCurrencyId, N''),
           @InvValue = j.invoiceValue, @InvCur = NULLIF(j.invValCurrencyId, N''), @AssRate = j.assessableRate, @AssValue = j.assessableValue
    FROM OPENJSON(@BillJson) WITH (
        billNo NVARCHAR(50) '$.billNo', billDate DATE '$.billDate', jobNo NVARCHAR(50) '$.jobNo', customerId NVARCHAR(50) '$.customerId', shipmentModeId NVARCHAR(50) '$.shipmentModeId', destinationId NVARCHAR(200) '$.destinationId', remarks NVARCHAR(2000) '$.remarks',
        agComm DECIMAL(18,2) '$.agComm', onInvVal DECIMAL(18,2) '$.onInvVal', amount DECIMAL(18,2) '$.amount', specialDiscount DECIMAL(18,2) '$.specialDiscount', lcValue DECIMAL(18,2) '$.lcValue', lcValCurrencyId NVARCHAR(50) '$.lcValCurrencyId',
        invoiceValue DECIMAL(18,2) '$.invoiceValue', invValCurrencyId NVARCHAR(50) '$.invValCurrencyId', assessableRate DECIMAL(18,2) '$.assessableRate', assessableValue DECIMAL(18,2) '$.assessableValue') j;

    DECLARE @Chc TABLE (RowNo INT IDENTITY(1,1), CHCID NVARCHAR(50), BillHead NVARCHAR(500), Descr NVARCHAR(500), Amount DECIMAL(18,2), IsRec NVARCHAR(50));
    INSERT INTO @Chc (CHCID, BillHead, Descr, Amount, IsRec)
    SELECT ISNULL(chcid, N''), billHead, description, ISNULL(billAmount, 0), CASE WHEN isReceiptable LIKE N'Y%' THEN N'Y' WHEN isReceiptable LIKE N'N%' THEN N'N' ELSE N'' END
    FROM OPENJSON(@BillJson, '$.chcItems') WITH (chcid NVARCHAR(50) '$.chcid', billHead NVARCHAR(500) '$.billHead', description NVARCHAR(500) '$.description', billAmount DECIMAL(18,2) '$.billAmount', isReceiptable NVARCHAR(50) '$.isReceiptable');

    DECLARE @Exp TABLE (RowNo INT IDENTITY(1,1), HeadID NVARCHAR(50), BillHead NVARCHAR(500), Confirm DECIMAL(18,2), Amount DECIMAL(18,2));
    INSERT INTO @Exp (HeadID, BillHead, Confirm, Amount)
    SELECT ISNULL(expenseHeadId, N''), billHead, confirmAmt, ISNULL(billAmt, 0)
    FROM OPENJSON(@BillJson, '$.expenseItems') WITH (expenseHeadId NVARCHAR(50) '$.expenseHeadId', billHead NVARCHAR(500) '$.billHead', confirmAmt DECIMAL(18,2) '$.confirmAmt', billAmt DECIMAL(18,2) '$.billAmt');

    /* one save at a time per job, locked before anything is read */
    IF @Action = N'SAVE'
    BEGIN
        SET @Res = N'BILL_POST_' + ISNULL(@JobNo, N'');
        BEGIN TRANSACTION;
        EXEC @Lock = sp_getapplock @Resource = @Res, @LockMode = 'Exclusive', @LockOwner = 'Transaction', @LockTimeout = 15000;
        IF @Lock < 0 BEGIN ROLLBACK TRANSACTION; THROW 50010, N'Another user is saving this bill. Try again.', 1; END
    END

    DECLARE @DocTC NUMERIC(18,0), @DocCustomer NVARCHAR(50), @DocMode NVARCHAR(50), @BillTC NUMERIC(18,0), @OtherBill NVARCHAR(50), @BranchCode NVARCHAR(50),
            @CustomerName NVARCHAR(300), @ModeName NVARCHAR(100), @RevCode NVARCHAR(50), @CustCode NVARCHAR(50), @CustAcc NVARCHAR(400), @RevAcc NVARCHAR(400), @DiscCode NVARCHAR(50), @DiscAcc NVARCHAR(400),
            @VCode NVARCHAR(50), @VNo NVARCHAR(50), @VStatus NVARCHAR(20), @VDate DATE, @OldNarration NVARCHAR(MAX), @Received DECIMAL(18,2) = 0, @LineTotal DECIMAL(18,2), @Net DECIMAL(18,2),
            @Narration NVARCHAR(MAX) = N'', @Info NVARCHAR(200) = N'', @SameJournal BIT = 0;

    SELECT TOP (1) @DocTC = TC, @DocCustomer = CustomerID, @DocMode = ExpenseTypeID, @BranchCode = NULLIF(BranchCode, N'') FROM dbo.Sep_Documentation WHERE JobNo = @JobNo ORDER BY TC;
    SET @BillNo = ISNULL(@BillNo, @JobNo);
    SELECT TOP (1) @BillTC = TC, @OtherBill = JobNo FROM dbo.CF_BillEntry WHERE BillNo = @BillNo ORDER BY TC DESC;
    IF NULLIF(@JobNo, N'') IS NULL SET @Err = N'Select a job first.';
    ELSE IF @DocTC IS NULL SET @Err = N'Job ' + @JobNo + N' is not found.';
    ELSE IF @BillTC IS NOT NULL AND ISNULL(@OtherBill, @JobNo) <> @JobNo SET @Err = N'Bill No. ' + @BillNo + N' already belongs to job ' + @OtherBill + N'.';
    IF @Err IS NULL AND @BillTC IS NULL
    BEGIN
        SET @OtherBill = NULL;
        SELECT TOP (1) @OtherBill = BillNo FROM dbo.CF_BillEntry WHERE JobNo = @JobNo;
        IF @OtherBill IS NOT NULL SET @Err = N'This job is already billed. Bill No. ' + @OtherBill + N'.';
    END

    SET @CustomerID = ISNULL(@CustomerID, @DocCustomer);
    SET @ModeID     = ISNULL(@ModeID, @DocMode);
    SET @BillDate   = ISNULL(@BillDate, CAST(@Now AS DATE));
    SET @LineTotal  = ISNULL((SELECT SUM(Amount) FROM @Chc), 0) + ISNULL((SELECT SUM(Amount) FROM @Exp), 0);
    IF ISNULL(@Amount, 0) <= 0 SET @Amount = @LineTotal;
    SET @Net = @Amount - @Discount;

    IF @Err IS NULL AND (EXISTS (SELECT 1 FROM @Chc WHERE Amount < 0) OR EXISTS (SELECT 1 FROM @Exp WHERE Amount < 0)) SET @Err = N'A bill line cannot be negative.';
    IF @Err IS NULL AND @Amount <= 0 SET @Err = N'Enter the bill amount, or include at least one charge.';
    IF @Err IS NULL AND @Discount < 0 SET @Err = N'Special discount cannot be negative.';
    IF @Err IS NULL AND @Net <= 0 SET @Err = N'Special discount must be less than the bill amount.';
    IF @Err IS NULL AND @BillDate > CAST(@Now AS DATE) SET @Err = N'Bill date cannot be in the future.';

    /* accounts: exact match only. A wrong customer is never used as a fallback. */
    IF @Err IS NULL
    BEGIN
        SELECT @CustomerName = LTRIM(RTRIM(CustomerName)) FROM dbo.Sales_Customer WHERE CustomerID = @CustomerID;
        SELECT TOP (1) @CustCode = AccCode, @CustAcc = AccName FROM dbo.vw_Acc_Account
        WHERE SubSubCode = N'10200100001' AND (KeyId = @CustomerID OR AccName = @CustomerName) ORDER BY CASE WHEN KeyId = @CustomerID THEN 0 ELSE 1 END, AccCode;

        SELECT @ModeName = LTRIM(RTRIM(ExpenseType)), @RevCode = NULLIF(LTRIM(RTRIM(RevenueLedgerCodeNo)), N'') FROM dbo.CF_Def_ExpenseType WHERE ExpenseTypeID = @ModeID;
        SELECT TOP (1) @RevCode = AccCode, @RevAcc = AccName FROM dbo.vw_Acc_Account
        WHERE GroupCode LIKE N'4%' AND (AccCode = @RevCode OR SubSubCode = @RevCode) ORDER BY AccCode;

        IF @CustomerName IS NULL SET @Err = N'The customer of this job is not found.';
        ELSE IF @CustCode IS NULL SET @Err = N'Customer ' + @CustomerName + N' (' + @CustomerID + N') has no Trade Receivable account in the Chart of Accounts. Create it first.';
        ELSE IF @RevAcc IS NULL SET @Err = N'Shipment mode ' + ISNULL(@ModeName, N'') + N' has no revenue account. Set Revenue Ledger in Shipment Mode setup.';
    END
    IF @Err IS NULL AND @Discount > 0
    BEGIN
        SELECT TOP (1) @DiscCode = AccCode, @DiscAcc = AccName FROM dbo.vw_Acc_Account WHERE SubSubCode = N'30201400001' ORDER BY AccCode;
        IF @DiscCode IS NULL SET @Err = N'Special Discount account (30201400001) is not in the Chart of Accounts.';
    END

    /* payments and voucher of an existing bill */
    IF @Err IS NULL AND @BillTC IS NOT NULL
    BEGIN
        SELECT @Received = ISNULL(SUM(Amount), 0) FROM dbo.PaymentReceiveDetails WHERE InvoiceNo = @BillNo;
        SELECT @VCode = VoucherEntryCodeNo, @VNo = VoucherNo, @VStatus = Status, @VDate = VoucherDate, @OldNarration = Narration FROM dbo.fn_Acc_SourceVoucher(N'BILL', @BillNo);
        SET @Money = CONVERT(NVARCHAR(30), CAST(@Received AS MONEY), 1);
        IF @Received > @Net SET @Err = N'Tk. ' + @Money + N' is already received against this bill. The net amount cannot be less than that.';
    END

    /* journal */
    DECLARE @J TABLE (RowNo INT IDENTITY(1,1) PRIMARY KEY, AccCode NVARCHAR(50), AccName NVARCHAR(400), Debit DECIMAL(18,2), Credit DECIMAL(18,2));
    IF @Err IS NULL
    BEGIN
        INSERT INTO @J VALUES (@CustCode, @CustAcc, @Net, 0);
        IF @Discount > 0 INSERT INTO @J VALUES (@DiscCode, @DiscAcc, @Discount, 0);
        INSERT INTO @J VALUES (@RevCode, @RevAcc, 0, @Amount);
        SET @Narration = N'Being revenue recognized for ' + @ModeName + N' services rendered to ' + @CustomerName + N' against Job No. ' + @JobNo
                       + CASE WHEN @BillNo <> @JobNo THEN N', Bill No. ' + @BillNo ELSE N'' END
                       + CASE WHEN @Discount > 0 THEN N', after special discount of Tk. ' + CONVERT(NVARCHAR(30), CAST(@Discount AS MONEY), 1) ELSE N'' END + N'.';

        /* an approved voucher is not touched; the bill can still be saved when the accounts do not change */
        IF @VCode IS NOT NULL AND @VDate = @BillDate
           AND NOT EXISTS (SELECT AccCode, Debit, Credit FROM @J EXCEPT SELECT AccCode, DebitAmount, CreditAmount FROM dbo.Acc_VoucherEntryDetails WHERE VoucherEntryCodeNo = @VCode)
           AND (SELECT COUNT(*) FROM @J) = (SELECT COUNT(*) FROM dbo.Acc_VoucherEntryDetails WHERE VoucherEntryCodeNo = @VCode)
            SET @SameJournal = 1;
        IF @VStatus = N'Approved' AND @SameJournal = 0
            SET @Err = N'Voucher ' + @VNo + N' of this bill is approved in accounts. Amount, date, customer and shipment mode cannot be changed.';
    END

    IF @Amount <> @LineTotal AND @LineTotal > 0
        SET @Info = N'Included charges total Tk. ' + CONVERT(NVARCHAR(30), CAST(@LineTotal AS MONEY), 1) + N', bill amount is Tk. ' + CONVERT(NVARCHAR(30), CAST(@Amount AS MONEY), 1) + N'.';

    IF @Action = N'PREVIEW'
    BEGIN
        SELECT CAST(CASE WHEN @Err IS NULL THEN 1 ELSE 0 END AS BIT) AS Success, ISNULL(@Err, N'') AS Message, @VCode AS VoucherEntryCodeNo, @VNo AS VoucherNo,
               @BillDate AS VoucherDate, CASE WHEN @Err IS NULL THEN @Narration ELSE N'' END AS Narration, @Info AS CaseText, @BillNo AS ReferenceNo,
               N'Journal Voucher' AS VoucherTypeName, @Amount AS TotalDebit, @Amount AS TotalCredit;
        SELECT RowNo AS SN, AccCode, AccName, Debit, Credit FROM @J WHERE @Err IS NULL ORDER BY RowNo;
        RETURN;
    END

    IF @Err IS NOT NULL
    BEGIN
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW 50010, @Err, 1;
    END

    BEGIN TRY
        IF @BillTC IS NULL
        BEGIN
            INSERT INTO dbo.CF_BillEntry
                (BillNo, BillDate, JobNo, ExpenseTypeID, CustomerID, Address, MaterialDescription, BLNo, BLDate, BENo, BEDate, INVNo, INVDate, IPNo, IPDate, DocRecvDate,
                 CompanyCode, EmployeeID, MinimumAgencyCommission, OnInvoiceValue, Remarks, ContainerNo, Quantity, QUnitTypeID, DocWeight, WUnitTypeID,
                 LCValue, LCurrencyID, Destination, BillAmount, SpecialDiscount, InvoiceCurrencyID, InvoiceValue, AssessableRate, AssessableValue, ROTNo, LUser, LDate, LIP, LMAC)
            SELECT @BillNo, @BillDate, d.JobNo, @ModeID, @CustomerID, LEFT(d.CustomerAddress, 500), LEFT(d.MaterialDescription, 500), ISNULL(d.BillNo, N''), d.BLDate, d.BENo, d.BEDate, d.InvoiceNo, d.InvoiceDate, d.IPNo, d.IPDate, d.DocReceivedDate,
                   @CompanyCode, @EmployeeID, @AgComm, @OnInv, @Remarks, d.ContainerNo, d.Quntity1, d.Unit1, d.Quntity2, d.Unit2,
                   ISNULL(@LCValue, d.LCValue), ISNULL(@LCCur, d.CurrencyId), @Destination, @Amount, NULLIF(@Discount, 0), ISNULL(@InvCur, d.InvoiceCurrencyID), ISNULL(@InvValue, d.InvoiceValue),
                   ISNULL(@AssRate, d.AssessableRate), ISNULL(@AssValue, d.AssessableValue), d.Vessel_RottNo, @UserName, @Now, @LIP, @LMAC
            FROM dbo.Sep_Documentation d WHERE d.TC = @DocTC;
        END
        ELSE
        BEGIN
            UPDATE dbo.CF_BillEntry
            SET BillDate = @BillDate, ExpenseTypeID = @ModeID, CustomerID = @CustomerID, Remarks = @Remarks, Destination = @Destination, MinimumAgencyCommission = @AgComm,
                OnInvoiceValue = @OnInv, BillAmount = @Amount, SpecialDiscount = NULLIF(@Discount, 0), LCValue = ISNULL(@LCValue, LCValue), LCurrencyID = ISNULL(@LCCur, LCurrencyID),
                InvoiceValue = ISNULL(@InvValue, InvoiceValue), InvoiceCurrencyID = ISNULL(@InvCur, InvoiceCurrencyID), AssessableRate = ISNULL(@AssRate, AssessableRate),
                AssessableValue = ISNULL(@AssValue, AssessableValue), ModifyDate = @Now, LUser = @UserName, LIP = @LIP, LMAC = @LMAC
            WHERE TC = @BillTC;
            DELETE FROM dbo.CF_BillEntryDetails WHERE BillNo = @BillNo;
            DELETE FROM dbo.CF_BillEntryDetails_CHCHead WHERE BillNo = @BillNo;
        END

        INSERT INTO dbo.CF_BillEntryDetails_CHCHead (BillNo, JobNo, CHCID, BillAmount, LUser, LDate, LIP, LMAC, CompanyCode, EmployeeID, BillHead, CHCHeadDescription, IsReceiptable)
        SELECT @BillNo, @JobNo, CHCID, Amount, @UserName, @Now, @LIP, @LMAC, @CompanyCode, @EmployeeID, BillHead, Descr, IsRec FROM @Chc ORDER BY RowNo;

        INSERT INTO dbo.CF_BillEntryDetails (BillDetailsID, BillNo, ExpenseHeadID, ActualAmount, ExpenseBillAmount, BillHead, LUser, LDate, LIP, LMAC, CompanyCode, EmployeeID)
        SELECT RIGHT(N'0000' + CONVERT(NVARCHAR(5), RowNo), 4), @BillNo, HeadID, Confirm, Amount, BillHead, @UserName, @Now, @LIP, @LMAC, @CompanyCode, @EmployeeID FROM @Exp ORDER BY RowNo;

        IF @VStatus = N'Approved'
            SET @Info = N'Bill updated. Approved voucher ' + @VNo + N' is unchanged.';
        ELSE
        BEGIN
            DECLARE @LinesJson NVARCHAR(MAX) = (SELECT AccCode AS code, AccName AS name, Debit AS dr, Credit AS cr FROM @J ORDER BY RowNo FOR JSON PATH);
            SET @BranchCode = ISNULL(@BranchCode, N'02');
            SET @Info = CASE WHEN @BillTC IS NULL THEN N'Bill saved.' ELSE N'Bill updated.' END;
            EXEC dbo.usp_Acc_SaveVoucher @VoucherCode = @VCode OUTPUT, @VoucherNo = @VNo OUTPUT, @TypeCode = N'5', @Period = N'From Bill Entry', @VoucherDate = @BillDate, @Narration = @Narration,
                 @InvoiceNo = @BillNo, @Reference = @BillNo, @BranchCode = @BranchCode, @CompanyCode = @CompanyCode, @EmployeeID = @EmployeeID, @User = @UserName, @LIP = @LIP, @LMAC = @LMAC, @LinesJson = @LinesJson;
            SET @Info = @Info + N' Journal voucher ' + @VNo + N' posted.';
        END
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH

    SELECT CAST(1 AS BIT) AS Success, @Info AS Message, @VCode AS VoucherEntryCodeNo, @VNo AS VoucherNo, @BillDate AS VoucherDate, @Narration AS Narration, N'' AS CaseText,
           @BillNo AS ReferenceNo, N'Journal Voucher' AS VoucherTypeName, @Amount AS TotalDebit, @Amount AS TotalCredit;
    SELECT RowNo AS SN, AccCode, AccName, Debit, Credit FROM @J ORDER BY RowNo;
END
GO
