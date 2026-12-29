using GCTL.Core.ViewModels.Common;

namespace GCTL.Service.PaymentReceiveEntry
{
    /// <summary>Accounts of a payment receipt. Posting itself is in usp_PaymentReceive_SaveAndPost.</summary>
    public interface IPaymentReceiveJournalService
    {
        Task<string?> GetVoucherNoByPaymentReceiveIdAsync(string paymentReceiveId);
        Task<List<CommonSelectModel>> GetCashBankAccountsAsync(string? paymentModeCode);
    }
}
