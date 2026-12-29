/* =====================================================================================
   usp_PaymentReceive_SaveAndPost   (Payment Receive Entry)
   One procedure for preview, save and delete, with the receipt voucher and narration.
     @Action = 'PREVIEW' | 'SAVE' | 'DELETE'
   Journal (lines with no amount are left out)
     Dr  Cash or Bank                   amount - AIT - bank fee
     Dr  Advance Income Tax Payment     AIT
     Dr  Bank Charges & Commission      bank fee
     Cr  Trade Receivable - customer    amount settled against bills
     Cr  Customer Advance - customer    amount received above the bills
   Bills: the ticked bills ("invoices"), or typed bill numbers ("againstBillList"), or with
   "autoAllocate": true the customer's unpaid bills, oldest first. With none of them it is an advance.
   Voucher type: cash = CRV, bank = BRV. Saved with the payment in one transaction.
   Messages for the user are raised as error 50010.
   Safe to run multiple times.
   ===================================================================================== */
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE [dbo].[usp_PaymentReceive_SaveAndPost]
    @Action         NVARCHAR(10),
    @PaymentJson    NVARCHAR(MAX) = NULL,
    @PaymentIdsJson NVARCHAR(MAX) = NULL,      -- ["PRN26000001"]
    @UserName       NVARCHAR(50)  = NULL,
    @EmployeeID     NVARCHAR(50)  = NULL,
    @CompanyCode    NVARCHAR(50)  = NULL,
    @LIP            NVARCHAR(50)  = NULL,
    @LMAC           NVARCHAR(50)  = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @Err NVARCHAR(500), @Now DATETIME = GETDATE(), @Lock INT, @Res NVARCHAR(255);
    SET @UserName    = ISNULL(NULLIF(@UserName, N''), N'System');
    SET @EmployeeID  = ISNULL(@EmployeeID, N'');
    SET @CompanyCode = ISNULL(NULLIF(@CompanyCode, N''), N'001');
    SET @LIP = ISNULL(@LIP, N''); SET @LMAC = ISNULL(@LMAC, N'');

    /* ================================= DELETE ================================= */
    IF @Action = N'DELETE'
    BEGIN
        DECLARE @Del TABLE (Id NVARCHAR(50) PRIMARY KEY, VCode NVARCHAR(50), VNo NVARCHAR(50), VStatus NVARCHAR(20));
        BEGIN TRY
            BEGIN TRANSACTION;
            INSERT INTO @Del (Id, VCode, VNo, VStatus)
            SELECT p.PaymentReceiveID, v.VoucherEntryCodeNo, v.VoucherNo, v.Status
            FROM (SELECT DISTINCT i.PaymentReceiveID FROM dbo.PaymentReceive i WITH (UPDLOCK, HOLDLOCK) WHERE i.PaymentReceiveID IN (SELECT [value] FROM OPENJSON(@PaymentIdsJson))) p
            OUTER APPLY dbo.fn_Acc_SourceVoucher(N'PAYMENT', p.PaymentReceiveID) v;

            IF NOT EXISTS (SELECT 1 FROM @Del) SET @Err = N'Select at least one payment to delete.';
            IF @Err IS NULL
                SELECT TOP (1) @Err = N'Payment ' + Id + N' cannot be deleted. Voucher ' + VNo + N' is already approved in accounts.' FROM @Del WHERE VStatus = N'Approved';
            IF @Err IS NOT NULL THROW 50010, @Err, 1;

            DECLARE @H TABLE (Seq INT IDENTITY(1,1), TableName NVARCHAR(100), KeyNo NVARCHAR(50), Data NVARCHAR(MAX));
            INSERT INTO @H (TableName, KeyNo, Data)
            SELECT N'PaymentReceive', d.Id, (SELECT * FROM dbo.PaymentReceive b WHERE b.PaymentReceiveID = d.Id FOR JSON PATH) FROM @Del d;
            INSERT INTO @H (TableName, KeyNo, Data)
            SELECT N'PaymentReceiveDetails', d.Id, (SELECT * FROM dbo.PaymentReceiveDetails b WHERE b.PaymentReceiveID = d.Id FOR JSON PATH) FROM @Del d;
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
            DELETE FROM dbo.PaymentReceiveDetails WHERE PaymentReceiveID IN (SELECT Id FROM @Del);
            DELETE FROM dbo.PaymentReceive WHERE PaymentReceiveID IN (SELECT Id FROM @Del);
            COMMIT TRANSACTION;
        END TRY
        BEGIN CATCH
            IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
            THROW;
        END CATCH
        SELECT CAST(1 AS BIT) AS Success, CONVERT(NVARCHAR(10), COUNT(*)) + CASE WHEN COUNT(*) = 1 THEN N' payment' ELSE N' payments' END + N' deleted with the receipt voucher.' AS Message FROM @Del;
        RETURN;
    END

    /* ============================= PREVIEW and SAVE ============================= */
    DECLARE @TC NUMERIC(18,0), @Id NVARCHAR(50), @Date DATE, @MRNo NVARCHAR(50), @MRDate DATE, @CustomerID NVARCHAR(50), @BillText NVARCHAR(MAX), @PayType NVARCHAR(50), @Mode NVARCHAR(50),
            @AccNo NVARCHAR(50), @Amount DECIMAL(18,2), @Fee DECIMAL(18,2), @AIT DECIMAL(18,2), @Challan NVARCHAR(100), @AITInv NVARCHAR(500), @AITFile NVARCHAR(250), @Remarks NVARCHAR(200),
            @ReceivedBy NVARCHAR(50), @ChequeNo NVARCHAR(50), @ChequeBank NVARCHAR(50), @Auto BIT = 0;

    SELECT @TC = NULLIF(j.tc, 0), @Id = NULLIF(LTRIM(RTRIM(j.paymentReceiveId)), N''), @Date = ISNULL(j.paymentReceiveDate, CAST(@Now AS DATE)), @MRNo = NULLIF(LTRIM(RTRIM(j.mrNo)), N''), @MRDate = ISNULL(j.mrDate, CAST(@Now AS DATE)),
           @CustomerID = NULLIF(LTRIM(RTRIM(j.customerId)), N''), @BillText = NULLIF(LTRIM(RTRIM(j.againstBillList)), N''), @Auto = ISNULL(j.autoAllocate, 0), @PayType = ISNULL(NULLIF(j.paymentTypeId, N''), N'01'), @Mode = ISNULL(NULLIF(j.paymentModeCode, N''), N'001'),
           @AccNo = NULLIF(LTRIM(RTRIM(j.depositedACNo)), N''), @Amount = ISNULL(j.amount, 0), @Fee = ISNULL(j.bankFeeOnlineCharge, 0), @AIT = ISNULL(j.ait, 0), @Challan = NULLIF(LTRIM(RTRIM(j.aitChallanNo)), N''),
           @AITInv = j.aitInvoiceNo, @AITFile = j.aitChallanUpload, @Remarks = j.remarks, @ReceivedBy = j.receivedby, @ChequeNo = j.chequeNo, @ChequeBank = j.bankName
    FROM OPENJSON(@PaymentJson) WITH (
        tc NUMERIC(18,0) '$.tc', paymentReceiveId NVARCHAR(50) '$.paymentReceiveId', paymentReceiveDate DATE '$.paymentReceiveDate', mrNo NVARCHAR(50) '$.mrNo', mrDate DATE '$.mrDate', customerId NVARCHAR(50) '$.customerId', againstBillList NVARCHAR(MAX) '$.againstBillList', autoAllocate BIT '$.autoAllocate', paymentTypeId NVARCHAR(50) '$.paymentTypeId', paymentModeCode NVARCHAR(50) '$.paymentModeCode',
        depositedACNo NVARCHAR(50) '$.depositedACNo', amount DECIMAL(18,2) '$.amount', bankFeeOnlineCharge DECIMAL(18,2) '$.bankFeeOnlineCharge', ait DECIMAL(18,2) '$.ait', aitChallanNo NVARCHAR(100) '$.aitChallanNo', aitInvoiceNo NVARCHAR(500) '$.aitInvoiceNo', aitChallanUpload NVARCHAR(250) '$.aitChallanUpload', remarks NVARCHAR(200) '$.remarks',
        receivedby NVARCHAR(50) '$.receivedby', chequeNo NVARCHAR(50) '$.chequeNo', bankName NVARCHAR(50) '$.bankName') j;

    IF @Action = N'SAVE'
    BEGIN
        SET @Res = N'PAYMENT_POST_' + ISNULL(@CustomerID, N'');      -- one payment at a time per customer: a bill can never be paid twice
        BEGIN TRANSACTION;
        EXEC @Lock = sp_getapplock @Resource = @Res, @LockMode = 'Exclusive', @LockOwner = 'Transaction', @LockTimeout = 15000;
        IF @Lock < 0 BEGIN ROLLBACK TRANSACTION; THROW 50010, N'Another user is receiving a payment from this customer. Try again.', 1; END
    END

    DECLARE @IsCash BIT = CASE WHEN @Mode IN (N'001', N'Cash') THEN 1 ELSE 0 END, @CustomerName NVARCHAR(300), @CustCode NVARCHAR(50), @CustAcc NVARCHAR(400), @BankCode NVARCHAR(50), @BankAcc NVARCHAR(400),
            @AdvCode NVARCHAR(50), @AdvAcc NVARCHAR(400), @TaxCode NVARCHAR(50), @TaxAcc NVARCHAR(400), @FeeCode NVARCHAR(50), @FeeAcc NVARCHAR(400), @VCode NVARCHAR(50), @VNo NVARCHAR(50), @VStatus NVARCHAR(20), @VType NVARCHAR(50),
            @Settled DECIMAL(18,2) = 0, @Advance DECIMAL(18,2) = 0, @Bills NVARCHAR(MAX), @BillCount INT = 0, @HeadBill NVARCHAR(60), @FirstBill NVARCHAR(100), @LastBill NVARCHAR(100), @Narration NVARCHAR(MAX) = N'', @TypeCode NVARCHAR(5), @OldId NVARCHAR(50), @Info NVARCHAR(200) = N'';
    SET @TypeCode = CASE WHEN @IsCash = 1 THEN N'3' ELSE N'1' END;

    IF @TC IS NOT NULL
    BEGIN
        SELECT @OldId = PaymentReceiveID FROM dbo.PaymentReceive WHERE AutoID = @TC;
        IF @OldId IS NULL SET @Err = N'This payment is not found. It may have been deleted.'; ELSE SET @Id = @OldId;
        SELECT @VCode = VoucherEntryCodeNo, @VNo = VoucherNo, @VStatus = Status, @VType = VoucherType_Code FROM dbo.fn_Acc_SourceVoucher(N'PAYMENT', @Id);
        IF @Err IS NULL AND @VStatus = N'Approved' SET @Err = N'Voucher ' + @VNo + N' of this payment is approved in accounts. The payment cannot be changed.';
    END

    IF @Err IS NULL AND @CustomerID IS NULL SET @Err = N'Select a customer from the list.';
    IF @Err IS NULL AND @Amount <= 0 SET @Err = N'Enter a payment amount greater than zero.';
    IF @Err IS NULL AND (@AIT < 0 OR @Fee < 0) SET @Err = N'AIT and bank fee cannot be negative.';
    IF @Err IS NULL AND @AIT > 0 AND @Challan IS NULL SET @Err = N'Enter the AIT Challan No. for the AIT amount.';
    IF @Err IS NULL AND @IsCash = 1 AND @Fee > 0 SET @Err = N'A cash payment has no bank fee.';
    IF @Err IS NULL AND @AIT + @Fee >= @Amount SET @Err = N'AIT and bank fee together must be less than the payment amount.';
    IF @Err IS NULL AND @Date > CAST(@Now AS DATE) SET @Err = N'Payment date cannot be in the future.';

    /* accounts: exact match only */
    IF @Err IS NULL
    BEGIN
        SELECT @CustomerName = LTRIM(RTRIM(CustomerName)) FROM dbo.Sales_Customer WHERE CustomerID = @CustomerID;
        SELECT TOP (1) @CustCode = AccCode, @CustAcc = AccName FROM dbo.vw_Acc_Account
        WHERE SubSubCode = N'10200100001' AND (KeyId = @CustomerID OR AccName = @CustomerName) ORDER BY CASE WHEN KeyId = @CustomerID THEN 0 ELSE 1 END, AccCode;
        SELECT TOP (1) @BankCode = AccCode, @BankAcc = AccName FROM dbo.vw_Acc_Account
        WHERE (AccCode = @AccNo OR KeyId = @AccNo) AND ((@IsCash = 1 AND SubSubCode IN (N'10200400001', N'10200400002')) OR (@IsCash = 0 AND SubSubCode = N'10200400003')) ORDER BY AccCode;

        IF @CustomerName IS NULL SET @Err = N'The customer is not found.';
        ELSE IF @AccNo IS NULL SET @Err = CASE WHEN @IsCash = 1 THEN N'Select the cash account.' ELSE N'Select the bank account.' END;
        ELSE IF @BankCode IS NULL SET @Err = N'The selected ' + CASE WHEN @IsCash = 1 THEN N'cash' ELSE N'bank' END + N' account is not in the Chart of Accounts.';
        ELSE IF @CustCode IS NULL SET @Err = N'Customer ' + @CustomerName + N' (' + @CustomerID + N') has no Trade Receivable account in the Chart of Accounts. Create it first.';
    END
    IF @Err IS NULL AND @AIT > 0
    BEGIN
        SELECT @TaxCode = AccCode, @TaxAcc = AccName FROM dbo.vw_Acc_Account WHERE AccCode = N'1020030000100001';
        IF @TaxCode IS NULL SET @Err = N'Advance Income Tax Payment (1020030000100001) is not in the Chart of Accounts.';
    END
    IF @Err IS NULL AND @Fee > 0
    BEGIN
        SELECT @FeeCode = AccCode, @FeeAcc = AccName FROM dbo.vw_Acc_Account WHERE AccCode = N'3030020000100001';
        IF @FeeCode IS NULL SET @Err = N'Bank Charges & Commission (3030020000100001) is not in the Chart of Accounts.';
    END

    /* bills: ticked, typed, or the oldest unpaid ones. Filled in order until the payment is used up. */
    DECLARE @In TABLE (RowNo INT IDENTITY(1,1) PRIMARY KEY, BillNo NVARCHAR(100), Asked DECIMAL(18,2), Due DECIMAL(18,2), Alloc DECIMAL(18,2));
    IF @Err IS NULL
    BEGIN
        INSERT INTO @In (BillNo, Asked)
        SELECT LTRIM(RTRIM(i.invoiceNo)), i.amount
        FROM (SELECT CAST(x.[key] AS INT) AS k, COALESCE(JSON_VALUE(x.value, '$.invoiceNo'), JSON_VALUE(x.value, '$.InvoiceNo')) AS invoiceNo,
                     CAST(COALESCE(JSON_VALUE(x.value, '$.amount'), JSON_VALUE(x.value, '$.Amount')) AS DECIMAL(18,2)) AS amount
              FROM OPENJSON(@PaymentJson, '$.invoices') x) i
        WHERE NULLIF(LTRIM(RTRIM(i.invoiceNo)), N'') IS NOT NULL ORDER BY i.k;

        IF @Auto = 1 AND NOT EXISTS (SELECT 1 FROM @In)
            INSERT INTO @In (BillNo, Due)
            SELECT u.BillNo, u.Due
            FROM (SELECT b.BillNo, b.BillDate, b.TC, SUM(ISNULL(b.BillAmount, 0) - ISNULL(b.SpecialDiscount, 0) - ISNULL(r.Received, 0)) OVER (ORDER BY b.BillDate, b.TC ROWS UNBOUNDED PRECEDING) AS Running,
                         ISNULL(b.BillAmount, 0) - ISNULL(b.SpecialDiscount, 0) - ISNULL(r.Received, 0) AS Due
                  FROM dbo.CF_BillEntry b
                  LEFT JOIN (SELECT p.InvoiceNo, SUM(p.Amount) AS Received
                             FROM dbo.PaymentReceiveDetails p INNER JOIN dbo.CF_BillEntry o ON o.BillNo = p.InvoiceNo
                             WHERE o.CustomerID = @CustomerID AND (@TC IS NULL OR p.PaymentReceiveID <> @Id) GROUP BY p.InvoiceNo) r ON r.InvoiceNo = b.BillNo
                  WHERE b.CustomerID = @CustomerID AND ISNULL(b.BillAmount, 0) - ISNULL(b.SpecialDiscount, 0) > ISNULL(r.Received, 0)) u
            WHERE u.Running - u.Due < @Amount
            ORDER BY u.BillDate, u.TC;
        ELSE IF NOT EXISTS (SELECT 1 FROM @In) AND @BillText IS NOT NULL
            INSERT INTO @In (BillNo) SELECT LTRIM(RTRIM(value)) FROM STRING_SPLIT(REPLACE(REPLACE(@BillText, NCHAR(10), N','), N';', N','), N',') WHERE LTRIM(RTRIM(REPLACE(value, NCHAR(13), N''))) <> N'';

        UPDATE i SET i.Due = b.Net - ISNULL(r.Received, 0)
        FROM @In i
        CROSS APPLY (SELECT TOP (1) ISNULL(x.BillAmount, 0) - ISNULL(x.SpecialDiscount, 0) AS Net FROM dbo.CF_BillEntry x WHERE x.BillNo = i.BillNo AND x.CustomerID = @CustomerID) b
        OUTER APPLY (SELECT SUM(p.Amount) AS Received FROM dbo.PaymentReceiveDetails p WHERE p.InvoiceNo = i.BillNo AND (@Id IS NULL OR @TC IS NULL OR p.PaymentReceiveID <> @Id)) r
        WHERE i.Due IS NULL;

        SELECT TOP (1) @Err = N'Bill ' + BillNo + N' is not a bill of ' + @CustomerName + N'.' FROM @In WHERE Due IS NULL ORDER BY RowNo;
        IF @Err IS NULL SELECT TOP (1) @Err = N'Bill ' + BillNo + N' is in the list more than once.' FROM @In GROUP BY BillNo HAVING COUNT(*) > 1;
        IF @Err IS NULL SELECT TOP (1) @Err = N'Bill ' + BillNo + N' is already fully paid.' FROM @In WHERE Due <= 0 ORDER BY RowNo;
        IF @Err IS NULL SELECT TOP (1) @Err = N'Bill ' + BillNo + N' has a due of Tk. ' + CONVERT(NVARCHAR(30), CAST(Due AS MONEY), 1) + N'. Tk. ' + CONVERT(NVARCHAR(30), CAST(Asked AS MONEY), 1) + N' cannot be set against it.' FROM @In WHERE Asked > Due ORDER BY RowNo;
        IF @Err IS NULL
        BEGIN
            UPDATE i SET i.Alloc = CASE WHEN @Amount - c.Before <= 0 THEN 0 WHEN @Amount - c.Before < ISNULL(i.Asked, i.Due) THEN @Amount - c.Before ELSE ISNULL(i.Asked, i.Due) END
            FROM @In i INNER JOIN (SELECT x.RowNo, SUM(ISNULL(x.Asked, x.Due)) OVER (ORDER BY x.RowNo ROWS UNBOUNDED PRECEDING) - ISNULL(x.Asked, x.Due) AS Before FROM @In x) c ON c.RowNo = i.RowNo;
            DELETE FROM @In WHERE Alloc <= 0;
            SELECT @Settled = ISNULL(SUM(Alloc), 0), @BillCount = COUNT(*) FROM @In;
            SET @Advance = @Amount - @Settled;
            SELECT @Bills = STRING_AGG(CAST(BillNo AS NVARCHAR(MAX)), N' / ') WITHIN GROUP (ORDER BY RowNo) FROM @In;
            SELECT TOP (1) @LastBill = BillNo FROM @In ORDER BY RowNo DESC;
            SELECT TOP (1) @FirstBill = BillNo, @HeadBill = LEFT(BillNo, 42) + CASE WHEN @BillCount > 1 THEN N' +' + CONVERT(NVARCHAR(5), @BillCount - 1) ELSE N'' END FROM @In ORDER BY RowNo;
        END
    END

    IF @Err IS NULL AND @Advance > 0
    BEGIN
        SELECT TOP (1) @AdvCode = AccCode FROM dbo.vw_Acc_Account WHERE SubSubCode = N'20301000001' AND KeyId = @CustomerID ORDER BY AccCode;
        SET @AdvAcc = N'Customer Advance - ' + @CustomerName + N' (' + @CustomerID + N')';
        IF @AdvCode IS NULL AND NOT EXISTS (SELECT 1 FROM dbo.Acc_SubsidiaryLedger WHERE SubsidiaryLedgerCodeNo = N'20301000001')
            SET @Err = N'Tk. ' + CONVERT(NVARCHAR(30), CAST(@Advance AS MONEY), 1) + N' is more than the selected bills. Customer Advance (20301000001) is not in the Chart of Accounts yet. Run ACC_Setup_CustomerAdvance.sql, or select more bills.';
    END

    /* journal and narration */
    DECLARE @J TABLE (RowNo INT IDENTITY(1,1) PRIMARY KEY, AccCode NVARCHAR(50), AccName NVARCHAR(400), Debit DECIMAL(18,2), Credit DECIMAL(18,2));
    IF @Err IS NULL
    BEGIN
        INSERT INTO @J VALUES (@BankCode, @BankAcc, @Amount - @AIT - @Fee, 0);
        IF @AIT > 0     INSERT INTO @J VALUES (@TaxCode, @TaxAcc, @AIT, 0);
        IF @Fee > 0     INSERT INTO @J VALUES (@FeeCode, @FeeAcc, @Fee, 0);
        IF @Settled > 0 INSERT INTO @J VALUES (@CustCode, @CustAcc, 0, @Settled);
        IF @Advance > 0 INSERT INTO @J VALUES (ISNULL(@AdvCode, N'(new)'), @AdvAcc, 0, @Advance);

        SET @Narration = CASE WHEN @Settled = 0 THEN N'Received advance payment from ' + @CustomerName + N' for future C&F services' 
                              /* a long list stays readable: the bills themselves are in the bill ledger and the payment */
                              WHEN @BillCount > 25 THEN N'Received payment from ' + @CustomerName + N' against ' + CONVERT(NVARCHAR(10), @BillCount) + N' bills, from ' + @FirstBill + N' to ' + @LastBill
                              ELSE N'Received payment from ' + @CustomerName + N' against ' + @Bills END
                       + CASE WHEN @AIT > 0 THEN N'; AIT deducted as per challan ' + @Challan ELSE N'' END
                       + CASE WHEN @Fee > 0 THEN N'; bank charge deducted by bank' ELSE N'' END
                       + CASE WHEN @Settled > 0 AND @Advance > 0 THEN N'; excess received as advance for future C&F services' ELSE N'' END + N'.';
    END

    IF @Action = N'PREVIEW'
    BEGIN
        SELECT CAST(CASE WHEN @Err IS NULL THEN 1 ELSE 0 END AS BIT) AS Success, ISNULL(@Err, N'') AS Message, @VCode AS VoucherEntryCodeNo, CASE WHEN @VType = @TypeCode THEN @VNo END AS VoucherNo, @Date AS VoucherDate,
               CASE WHEN @Err IS NULL THEN @Narration ELSE N'' END AS Narration, CASE WHEN @Settled = 0 THEN N'Advance' WHEN @Advance > 0 THEN N'Bills and advance' ELSE N'Bill settlement' END AS CaseText, @Id AS ReferenceNo,
               CASE WHEN @IsCash = 1 THEN N'Cash Receipt Voucher' ELSE N'Bank Receipt Voucher' END AS VoucherTypeName, @Amount AS TotalDebit, @Amount AS TotalCredit,
               @BillCount AS BillCount, CASE WHEN @BillCount > 25 THEN @FirstBill + N' to ' + @LastBill ELSE REPLACE(@Bills, N' / ', N', ') END AS Bills;
        SELECT RowNo AS SN, AccCode, AccName, Debit, Credit FROM @J WHERE @Err IS NULL ORDER BY RowNo;
        RETURN;
    END

    IF @Err IS NOT NULL
    BEGIN
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW 50010, @Err, 1;
    END

    BEGIN TRY
        DECLARE @YY NCHAR(2) = RIGHT(CONVERT(NCHAR(4), YEAR(@Now)), 2), @Last NVARCHAR(50);

        /* first advance of this customer: open the account under Customer Advance */
        IF @Advance > 0 AND @AdvCode IS NULL
        BEGIN
            SELECT @Last = MAX(GeneralLedgerCodeNo) FROM dbo.Acc_GeneralLedger WITH (UPDLOCK, HOLDLOCK) WHERE GeneralLedgerCodeNo LIKE N'20301000001[0-9][0-9][0-9][0-9][0-9]';
            SET @AdvCode = N'20301000001' + RIGHT(N'00000' + CONVERT(NVARCHAR(10), ISNULL(CONVERT(INT, RIGHT(@Last, 5)), 0) + 1), 5);
            INSERT INTO dbo.Acc_GeneralLedger (GroupLedgerCodeNo, ControlLedgerCodeNo, SubControlLedgerCodeNo, SubsidiaryLedgerCodeNo, GeneralLedgerCodeNo, GeneralLedgerName, ShortName, OpeningBalance, TrType, OpeningDate, IsActive, LUser, LDate, LIP, LMAC)
            SELECT GroupLedgerCodeNo, ControlLedgerCodeNo, SubControlLedgerCodeNo, SubsidiaryLedgerCodeNo, @AdvCode, @CustomerID, LEFT(@CustomerName, 50), 0, 'Cr', CAST(@Now AS DATE), 'Y', @UserName, @Now, @LIP, @LMAC
            FROM dbo.Acc_SubsidiaryLedger WHERE SubsidiaryLedgerCodeNo = N'20301000001';
            UPDATE @J SET AccCode = @AdvCode WHERE AccCode = N'(new)';
        END

        IF @TC IS NULL
        BEGIN
            /* numbers are given here, not when the page opens, so two users can never get the same one */
            EXEC @Lock = sp_getapplock @Resource = N'PAYMENT_RECEIVE_NUMBER', @LockMode = 'Exclusive', @LockOwner = 'Transaction', @LockTimeout = 15000;
            IF @Lock < 0 THROW 50010, N'The payment number is in use. Try again.', 1;
            SET @Last = NULL;
            SELECT @Last = MAX(PaymentReceiveID) FROM dbo.PaymentReceive WITH (UPDLOCK, HOLDLOCK) WHERE PaymentReceiveID LIKE N'PRN' + @YY + N'[0-9][0-9][0-9][0-9][0-9][0-9]';
            SET @Id = N'PRN' + @YY + RIGHT(N'000000' + CONVERT(NVARCHAR(10), ISNULL(CONVERT(INT, RIGHT(@Last, 6)), 0) + 1), 6);
            SET @Last = NULL;
            SELECT @Last = MAX(MRNo) FROM dbo.PaymentReceive WITH (UPDLOCK, HOLDLOCK) WHERE MRNo LIKE N'MRN' + @YY + N'[0-9][0-9][0-9][0-9][0-9][0-9]';
            SET @MRNo = N'MRN' + @YY + RIGHT(N'000000' + CONVERT(NVARCHAR(10), ISNULL(CONVERT(INT, RIGHT(@Last, 6)), 0) + 1), 6);

            INSERT INTO dbo.PaymentReceive
                (PaymentReceiveID, PaymentReceiveDate, MRNo, MRDate, CustomerID, AgainstBillList, PaymentTypeID, PaymentModeCode, Amount, BankFeeOnlineCharge, AIT, AITChallanNo, AITInvoiceNo, AITChallanUpload,
                 Remarks, Receivedby, DepositedACNo, ChequeNo, ChequeBank, IsChequeVerified, TransferredBank, TransferredACName, TransferredACNo, TransfterMobileNo, DepositMobileNo, LUser, LDate, LIP, LMAC, CompanyCode, EmployeeID)
            VALUES
                (@Id, @Date, @MRNo, @MRDate, @CustomerID, ISNULL(REPLACE(@Bills, N' / ', N', '), N''), @PayType, @Mode, @Amount, @Fee, @AIT, ISNULL(@Challan, N''), ISNULL(@AITInv, N''), ISNULL(@AITFile, N''),
                 ISNULL(@Remarks, N''), ISNULL(@ReceivedBy, N''), @BankCode, ISNULL(@ChequeNo, N''), ISNULL(@ChequeBank, N''), N'', N'', N'', N'', N'', N'', @UserName, @Now, @LIP, @LMAC, @CompanyCode, @EmployeeID);
            SET @TC = SCOPE_IDENTITY();
            SET @Info = N'Payment ' + @Id + N' saved.';
        END
        ELSE
        BEGIN
            UPDATE dbo.PaymentReceive
            SET PaymentReceiveDate = @Date, MRDate = @MRDate, CustomerID = @CustomerID, AgainstBillList = ISNULL(REPLACE(@Bills, N' / ', N', '), N''), PaymentTypeID = @PayType, PaymentModeCode = @Mode, Amount = @Amount,
                BankFeeOnlineCharge = @Fee, AIT = @AIT, AITChallanNo = ISNULL(@Challan, N''), AITInvoiceNo = ISNULL(@AITInv, N''), AITChallanUpload = COALESCE(NULLIF(@AITFile, N''), AITChallanUpload, N''),
                Remarks = ISNULL(@Remarks, N''), Receivedby = ISNULL(@ReceivedBy, N''), DepositedACNo = @BankCode, ModifyDate = @Now, LUser = @UserName, LIP = @LIP, LMAC = @LMAC
            WHERE AutoID = @TC;
            DELETE FROM dbo.PaymentReceiveDetails WHERE PaymentReceiveID = @Id;
            SET @Info = N'Payment ' + @Id + N' updated.';
        END

        INSERT INTO dbo.PaymentReceiveDetails (PaymentReceiveID, InvoiceNo, Amount) SELECT @Id, BillNo, Alloc FROM @In ORDER BY RowNo;

        /* cash changed to bank or back: the voucher needs a number of the other type */
        IF @VCode IS NOT NULL
        BEGIN
            DELETE FROM dbo.Acc_VoucherInvoicePaymentReceived WHERE VoucherNo = @VNo;
            IF @VType <> @TypeCode
            BEGIN
                DELETE FROM dbo.Acc_VoucherEntryDetails WHERE VoucherEntryCodeNo = @VCode;
                DELETE FROM dbo.Acc_VoucherEntry WHERE VoucherEntryCodeNo = @VCode;
                SET @VCode = NULL;
            END
        END

        DECLARE @LinesJson NVARCHAR(MAX) = (SELECT AccCode AS code, AccName AS name, Debit AS dr, Credit AS cr FROM @J ORDER BY RowNo FOR JSON PATH), @BranchCode NVARCHAR(50);
        SELECT TOP (1) @BranchCode = NULLIF(BranchCode, N'') FROM dbo.HRM_Employee WHERE EmployeeID = @EmployeeID;
        SET @BranchCode = ISNULL(@BranchCode, N'02');
        SET @HeadBill = ISNULL(@HeadBill, @Id);
        EXEC dbo.usp_Acc_SaveVoucher @VoucherCode = @VCode OUTPUT, @VoucherNo = @VNo OUTPUT, @TypeCode = @TypeCode, @Period = N'Payment Receive', @VoucherDate = @Date, @Narration = @Narration,
             @InvoiceNo = @HeadBill, @Reference = @Id, @BranchCode = @BranchCode, @CompanyCode = @CompanyCode, @EmployeeID = @EmployeeID, @User = @UserName, @LIP = @LIP, @LMAC = @LMAC, @LinesJson = @LinesJson;

        INSERT INTO dbo.Acc_VoucherInvoicePaymentReceived (VoucherNo, InvoiceNo, Amount, IsActive, LUser, LDate, LIP, LMAC)
        SELECT @VNo, BillNo, Alloc, 'Y', @UserName, @Now, @LIP, @LMAC FROM @In ORDER BY RowNo;

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH

    SELECT CAST(1 AS BIT) AS Success, @Info + N' Voucher ' + @VNo + N' posted.' AS Message, @VCode AS VoucherEntryCodeNo, @VNo AS VoucherNo, @Date AS VoucherDate, @Narration AS Narration, N'' AS CaseText, @Id AS ReferenceNo,
           CASE WHEN @IsCash = 1 THEN N'Cash Receipt Voucher' ELSE N'Bank Receipt Voucher' END AS VoucherTypeName, @Amount AS TotalDebit, @Amount AS TotalCredit;
    SELECT RowNo AS SN, AccCode, AccName, Debit, Credit FROM @J ORDER BY RowNo;
END
GO
