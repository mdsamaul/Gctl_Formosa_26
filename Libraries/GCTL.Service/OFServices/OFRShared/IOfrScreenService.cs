using GCTL.Core.DataTables;
using GCTL.Core.ViewModels.OFRSection.OFRShared;

namespace GCTL.Service.OFServices.OFRShared
{
    /// <summary>What both approval interfaces need. Every method calls one stored procedure.</summary>
    public interface IOfrScreenService
    {
        /// <summary>usp_OFR_GetGrid. approved = false: top grid, true: bottom grid.</summary>
        Task<PaginationResponse<T>> GetGridAsync<T>(PaginationRequest request, bool approved, OfrGridFilterVM? filter = null);

        /// <summary>usp_OFR_GetDetails. Header, expense lines and account lists in one call.</summary>
        Task<OfrJobVM> GetJobAsync(string? ofrNo, string? jobNo);

        /// <summary>usp_OFR_ApproveAndPost. preview = true returns the journal without saving.</summary>
        Task<OfrPostResultVM> PostAsync(OfrPostRequestVM model, bool preview, string? userName, string? ip, string? mac);

        /// <summary>usp_OFR_CancelApproval. Removes the approval and its voucher; the requisition waits for approval again.</summary>
        Task<OfrPostResultVM> CancelAsync(IEnumerable<string> ofrNos);

        /// <summary>Rpt_proc_OFRVoucherReport. bothScreens = true returns the advance and the adjust voucher.</summary>
        Task<OfrVoucherReportVM> GetVouchersAsync(string ofrNos, bool bothScreens);

        /// <summary>Rpt_proc_OFRVoucherReport with the job ledger.</summary>
        Task<OfrVoucherReportVM> GetJobLedgerAsync(string ofrNo);
    }
}
