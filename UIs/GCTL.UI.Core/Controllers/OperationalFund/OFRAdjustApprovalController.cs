using GCTL.Core.ViewModels.OFRSection.OFRAdjustApproval;
using GCTL.Core.ViewModels.OFRSection.OFRShared;
using GCTL.Service.OFRAdjustApproval;
using Microsoft.AspNetCore.Mvc;

namespace GCTL.UI.Core.Controllers
{
    /// <summary>Operational Fund Requisition Adjust Approval. Shared actions are in OfrScreenControllerBase.</summary>
    public class OFRAdjustApprovalController : OfrScreenControllerBase
    {
        public OFRAdjustApprovalController(IOFRAdjustApproval service) : base(service)
        {
        }

        protected override string ReportType => "OFR Final Report";

        #region Top grid: waiting for approval
        [HttpPost]
        public Task<IActionResult> GetAllRequisitionTopGrid(OfrGridFilterVM filter, int draw = 1, int pageNumber = 1, int pageSize = 10,
            string? searchTerm = null, string? sortColumn = "JobDate", string? sortOrder = "desc") =>
            GridAsync<OFRAdjustApprovalTopGridVM>(draw, pageNumber, pageSize, searchTerm, sortColumn, sortOrder, approved: false, filter);
        #endregion

        #region Bottom grid: approved, with journal voucher
        [HttpPost]
        public Task<IActionResult> GetAllRequisitionForBottomGrid(int draw = 1, int pageNumber = 1, int pageSize = 10,
            string? searchTerm = null, string? sortColumn = "TC", string? sortOrder = "desc") =>
            GridAsync<OFRAdjustApprovalBottomGridVM>(draw, pageNumber, pageSize, searchTerm, sortColumn, sortOrder, approved: true);
        #endregion
    }
}
