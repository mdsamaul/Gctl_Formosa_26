/* =====================================================================================
   usp_OFR_CancelApproval
   Delete button of both approval interfaces. The requisition itself is never deleted:
     @Screen = 'APPROVAL'  removes the advance voucher, the requisition goes back to Waiting for approval
     @Screen = 'ADJUST'    removes the adjustment voucher, the job goes back to Waiting for approval
   Refused when the voucher is already approved in accounts, or when a later step exists.
   @OFRNos = one requisition, or several separated by commas. All of them or none.
   Business errors are raised with number 50010 so the UI can show the message.
   Safe to run multiple times.
   ===================================================================================== */
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE [dbo].[usp_OFR_CancelApproval]
    @Screen NVARCHAR(10),
    @OFRNos NVARCHAR(MAX)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @IsAdjust BIT = CASE WHEN @Screen = N'ADJUST' THEN 1 ELSE 0 END, @Err NVARCHAR(1000), @OFRNo NVARCHAR(50), @Res NVARCHAR(255), @LockRc INT, @Now DATETIME = GETDATE(), @Count INT;
    DECLARE @O TABLE (OFRNo NVARCHAR(50) PRIMARY KEY, JobNo NVARCHAR(50), VoucherCode NVARCHAR(50), VoucherNo NVARCHAR(50), IsApproved NVARCHAR(50), Blocker NVARCHAR(200));

    IF @Screen NOT IN (N'APPROVAL', N'ADJUST') THROW 50010, N'Unknown screen.', 1;

    INSERT INTO @O (OFRNo) SELECT DISTINCT LEFT(LTRIM(RTRIM(value)), 50) FROM STRING_SPLIT(@OFRNos, N',') WHERE LTRIM(RTRIM(value)) <> N'';
    SELECT @Count = COUNT(*) FROM @O;
    IF @Count = 0 THROW 50010, N'Select at least one requisition.', 1;

    BEGIN TRY
        BEGIN TRANSACTION;

        /* the same lock as usp_OFR_ApproveAndPost, always in the same order */
        SELECT @OFRNo = MIN(OFRNo) FROM @O;
        WHILE @OFRNo IS NOT NULL
        BEGIN
            SET @Res = N'OFR_POST_' + @OFRNo;
            EXEC @LockRc = sp_getapplock @Resource = @Res, @LockMode = 'Exclusive', @LockOwner = 'Transaction', @LockTimeout = 15000;
            IF @LockRc < 0 THROW 50010, N'Another user is saving one of these requisitions. Try again.', 1;
            SELECT @OFRNo = MIN(OFRNo) FROM @O WHERE OFRNo > @OFRNo;
        END

        UPDATE o SET o.JobNo = e.JobNo,
               o.Blocker = CASE
                   WHEN @IsAdjust = 0 AND NULLIF(e.ApprovedUser, N'') IS NULL THEN N'is not approved'
                   WHEN @IsAdjust = 1 AND NULLIF(e.BillAdjustApprovalUser, N'') IS NULL THEN N'has no adjust approval'
                   WHEN @IsAdjust = 0 AND NULLIF(e.BillAdjustApprovalUser, N'') IS NOT NULL THEN N'has an adjust approval. Delete that in Adjust Approval first'
                   WHEN @IsAdjust = 0 AND EXISTS (SELECT 1 FROM dbo.CF_OperationalFundRequisitionDetails d WHERE d.OFRNo = e.OFRNo AND d.AdjustUser > N'')
                        THEN N'already has actual expenses entered. Remove the bill adjust entry first' END
        FROM @O o INNER JOIN dbo.CF_OperationalFundRequisitionEntry e ON e.OFRNo = o.OFRNo;

        UPDATE o SET o.VoucherCode = v.VoucherEntryCodeNo, o.VoucherNo = v.VoucherNo, o.IsApproved = v.IsApproved
        FROM @O o CROSS APPLY dbo.fn_OFR_Voucher(o.JobNo, @IsAdjust) v;

        SELECT TOP (1) @Err = N'Requisition ' + OFRNo + CASE WHEN JobNo IS NULL THEN N' was not found.' ELSE N' ' + Blocker + N'.' END
        FROM @O WHERE JobNo IS NULL OR Blocker IS NOT NULL ORDER BY OFRNo;
        IF @Err IS NULL
            SELECT TOP (1) @Err = N'Voucher ' + VoucherNo + N' of ' + OFRNo + N' is already approved in accounts, so it cannot be deleted.'
            FROM @O WHERE IsApproved IN (N'Y', N'1', N'Approved', N'Posted') ORDER BY OFRNo;
        IF @Err IS NOT NULL THROW 50010, @Err, 1;

        DELETE d FROM dbo.Acc_VoucherEntryDetails d INNER JOIN @O o ON o.VoucherCode = d.VoucherEntryCodeNo;
        DELETE v FROM dbo.Acc_VoucherEntry v INNER JOIN @O o ON o.VoucherCode = v.VoucherEntryCodeNo;

        IF @IsAdjust = 0
        BEGIN
            UPDATE d SET d.ActualAmount = 0, d.ModifyDate = @Now
            FROM dbo.CF_OperationalFundRequisitionDetails d INNER JOIN @O o ON o.OFRNo = d.OFRNo;
            UPDATE e SET e.ApprovedUser = NULL, e.ApprovedDate = NULL, e.ApprovedModifyDate = NULL, e.CashBank = N'', e.BankAccount = N''
            FROM dbo.CF_OperationalFundRequisitionEntry e INNER JOIN @O o ON o.OFRNo = e.OFRNo;
        END
        ELSE
        BEGIN
            UPDATE d SET d.AdjustApprovalAmount = 0, d.DifferentAmount2 = 0, d.AdjustDetailsCashBank = N'', d.AdjustDetailsBankAccount = N'', d.ModifyDate = @Now
            FROM dbo.CF_OperationalFundRequisitionDetails d INNER JOIN @O o ON o.OFRNo = d.OFRNo;
            UPDATE e SET e.BillAdjustApprovalUser = NULL, e.BillAdjustApproveDate = NULL, e.BillAdjustApproveModifyDate = NULL, e.CashBank2 = N'', e.BankAccount2 = N''
            FROM dbo.CF_OperationalFundRequisitionEntry e INNER JOIN @O o ON o.OFRNo = e.OFRNo;
        END

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH

    SELECT CAST(1 AS BIT) AS Success,
           CONVERT(NVARCHAR(10), @Count) + CASE WHEN @Count = 1 THEN N' approval and its journal voucher' ELSE N' approvals and their journal vouchers' END
           + N' deleted. Find ' + CASE WHEN @Count = 1 THEN N'it' ELSE N'them' END + N' again under Waiting for approval.' AS Message;
END
GO
