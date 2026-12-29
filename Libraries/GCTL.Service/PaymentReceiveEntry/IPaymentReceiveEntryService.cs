using GCTL.Core.DataTables;
using GCTL.Core.ViewModels.Accounts;
using GCTL.Core.ViewModels.OFRSection.OFRShared;
using GCTL.Core.ViewModels.PaymentReceiveEntry;

namespace GCTL.Service.PaymentReceiveEntry
{
    public interface IPaymentReceiveEntryService
    {
        // Grids (usp_PaymentReceive_GetGrid)
        Task<PaginationResponse<CustomerPaymentListViewModel>> GetCustomersAsync(PaginationRequest request, string? customerId);
        Task<DueInvoicePage> GetDueInvoicesAsync(PaginationRequest request, string customerId, string? editingPaymentId);
        Task<PaginationResponse<PaymentReceivedGridItemViewModel>> GetPaymentsAsync(PaginationRequest request, string? fromDate, string? toDate, string? customerId);

        // Preview, save and delete with receipt voucher (usp_PaymentReceive_SaveAndPost)
        Task<OfrPostResultVM> PreviewJournalAsync(PaymentReceiveEntrySetupViewModel model);
        Task<OfrPostResultVM> SaveAsync(PaymentReceiveEntrySetupViewModel model);
        Task<OfrPostResultVM> DeleteAsync(List<string> ids, UserInfoViewModel? user);

        // JV view, Voucher Report and bill ledger (Rpt_proc_VoucherReport)
        Task<OfrVoucherReportVM> GetVouchersAsync(IEnumerable<string> paymentIds, bool ledger = false);

        Task<PaymentReceiveEntrySetupViewModel?> GetByIdAsync(string code);
        Task<PaymentHistorySummaryViewModel?> GetPaymentHistorySummaryAsync(string customerCode);
        Task<List<PaymentListItemViewModel>> GetPaymentListAsync(string customerCode, DateTime fromDate, DateTime toDate, int pageIndex = 1, int pageSize = 10);

        // Permissions
        Task<bool> PagePermissionAsync(string accessCode);
        Task<bool> SavePermissionAsync(string accessCode);
        Task<bool> UpdatePermissionAsync(string accessCode);
        Task<bool> DeletePermissionAsync(string accessCode);
    }
}
