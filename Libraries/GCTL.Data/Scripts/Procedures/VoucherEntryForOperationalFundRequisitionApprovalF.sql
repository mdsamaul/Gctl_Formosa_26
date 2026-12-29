/* Kept so older callers still work. All posting rules are in usp_OFR_ApproveAndPost. */
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE [dbo].[VoucherEntryForOperationalFundRequisitionApprovalF]
    @JobNo NVARCHAR(50),
    @LUser NVARCHAR(50) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @OFRNo NVARCHAR(50) = (SELECT OFRNo FROM dbo.CF_OperationalFundRequisitionEntry WHERE JobNo = @JobNo);
    EXEC dbo.usp_OFR_ApproveAndPost @Screen = N'APPROVAL', @OFRNo = @OFRNo, @UserName = @LUser, @Silent = 1;
END
GO
