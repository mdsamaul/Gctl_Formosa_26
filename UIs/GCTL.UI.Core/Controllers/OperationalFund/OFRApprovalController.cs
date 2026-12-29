using GCTL.Core.ViewModels.OFRSection.OFRApproval;
using GCTL.Core.ViewModels.OFRSection.OFRShared;
using GCTL.Service.OFRApproval;
using Microsoft.AspNetCore.Mvc;

namespace GCTL.UI.Core.Controllers
{
    /// <summary>Operational Fund Requisition Approval. Shared actions are in OfrScreenControllerBase.</summary>
    public class OFRApprovalController : OfrScreenControllerBase
    {
        public OFRApprovalController(IOFRApproval service) : base(service)
        {
        }

        protected override string ReportType => "OFR Approval Report";

        #region Top grid: waiting for approval
        [HttpPost]
        public Task<IActionResult> GetAllRequisitionList(OfrGridFilterVM filter, int draw = 1, int pageNumber = 1, int pageSize = 10,
            string? searchTerm = null, string? sortColumn = "JobDate", string? sortOrder = "desc") =>
            GridAsync<OFRApprovalTopGridVM>(draw, pageNumber, pageSize, searchTerm, sortColumn, sortOrder, approved: false, filter);
        #endregion

        #region Bottom grid: approved, with journal voucher
        [HttpPost]
        public Task<IActionResult> GetAllRequisitionForTopGrid(int draw = 1, int pageNumber = 1, int pageSize = 10,
            string? searchTerm = null, string? sortColumn = "TC", string? sortOrder = "desc") =>
            GridAsync<OFRApprovalBottomGridVM>(draw, pageNumber, pageSize, searchTerm, sortColumn, sortOrder, approved: true);
        #endregion
    }
}
