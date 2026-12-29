using GCTL.Core.DataTables;
using GCTL.Core.ViewModels.OFRSection.OFRShared;
using GCTL.Service.OFRReport;
using GCTL.Service.OFServices.OFRShared;
using Microsoft.AspNetCore.Mvc;

namespace GCTL.UI.Core.Controllers
{
    /// <summary>
    /// Actions shared by OFRApprovalController and OFRAdjustApprovalController.
    /// Page permission is still checked per controller in BaseController.
    /// </summary>
    public abstract class OfrScreenControllerBase : BaseController
    {
        private readonly IOfrScreenService _screenService;

        protected OfrScreenControllerBase(IOfrScreenService service)
        {
            _screenService = service;
        }

        /// <summary>Report of the Export button: "OFR Approval Report" or "OFR Final Report".</summary>
        protected abstract string ReportType { get; }

        public IActionResult Index() => View();

        #region Load a job
        [HttpGet]
        public async Task<IActionResult> LoadJob(string? ofrNo, string? jobNo)
        {
            if (string.IsNullOrWhiteSpace(ofrNo) && string.IsNullOrWhiteSpace(jobNo))
                return Json(new { success = false, message = "Select a job first." });

            try
            {
                var job = await _screenService.GetJobAsync(ofrNo?.Trim(), jobNo?.Trim());
                if (job.Header == null)
                    return Json(new { success = false, message = "No requisition found for this job." });
                if (job.Lines.Count == 0)
                    return Json(new { success = false, message = "This requisition has no expense lines." });

                return Json(new { success = true, header = job.Header, lines = job.Lines, accounts = job.Accounts });
            }
            catch (Exception ex)
            {
                return ServerError(ex, "The job could not be loaded.");
            }
        }
        #endregion

        #region Journal preview and save
        [HttpPost]
        public Task<IActionResult> PreviewJournal([FromBody] OfrPostRequestVM model) => PostAsync(model, preview: true);

        [HttpPost]
        public Task<IActionResult> Approve([FromBody] OfrPostRequestVM model) => PostAsync(model, preview: false);

        private async Task<IActionResult> PostAsync(OfrPostRequestVM? model, bool preview)
        {
            if (model == null || string.IsNullOrWhiteSpace(model.OFRNo) || model.Lines == null || model.Lines.Count == 0)
                return Json(new OfrPostResultVM { Success = false, Message = "Select a job first." });

            try
            {
                return Json(await _screenService.PostAsync(model, preview, LoginInfo?.Username, LoginInfo?.IPAddress, LoginInfo?.MacAddress));
            }
            catch (Exception ex)
            {
                return ServerError(ex, preview ? "The journal could not be prepared." : "The approval was not saved. Nothing was changed.");
            }
        }
        #endregion

        #region Delete an approval
        [HttpPost]
        public async Task<IActionResult> CancelApproval([FromBody] List<string>? ofrNos)
        {
            if (ViewData["CanDelete"] is false)
                return Json(new { success = false, message = "You do not have permission to delete an approval." });
            if (ofrNos == null || ofrNos.Count == 0)
                return Json(new { success = false, message = "Select at least one OFR No." });

            try
            {
                var result = await _screenService.CancelAsync(ofrNos);
                return Json(new { success = result.Success, message = result.Message });
            }
            catch (Exception ex)
            {
                return ServerError(ex, "The approval was not deleted. Nothing was changed.");
            }
        }
        #endregion

        #region Export: Operational Fund Approval / Final report
        /// <summary>One file with the report of every selected requisition. format = pdf or excel.</summary>
        [HttpPost]
        public async Task<IActionResult> ExportReport([FromForm] string? ofrNos, [FromForm] string format = "pdf")
        {
            if (ViewData["CanPrint"] is false)
                return BadRequest(new { success = false, message = "You do not have permission to export this report." });
            if (string.IsNullOrWhiteSpace(ofrNos))
                return BadRequest(new { success = false, message = "Select at least one OFR No." });

            try
            {
                var reports = HttpContext.RequestServices.GetRequiredService<IOFRReportService>();
                var filter = new OFRReportFilter
                {
                    SelectedOfrNos = ofrNos,
                    OFRReportType = ReportType,
                    CacheStamp = Guid.NewGuid().ToString("N")       // always the amounts as they are now
                };
                if ((await reports.GetReportDataAsync(filter)).Count == 0)
                    return NotFound(new { success = false, message = "No report found for the selected requisition." });

                var file = await reports.ExportReportAsync(filter, format, LoginInfo?.Username ?? "");
                string name = ReportType.Replace("OFR", "Operational Fund").Replace(' ', '_') + "_" + DateTime.Now.ToString("yyyyMMdd_HHmm");
                return File(file.FileBytes, file.ContentType, name + Path.GetExtension(file.FileName));
            }
            catch (Exception ex)
            {
                return ServerError(ex, "The report could not be created.");
            }
        }
        #endregion

        #region JV view and Voucher Report
        /// <summary>JV view: both vouchers of the job and the job ledger.</summary>
        [HttpGet]
        public async Task<IActionResult> JournalView(string ofrNo)
        {
            if (string.IsNullOrWhiteSpace(ofrNo))
                return Json(new { success = false, message = "Requisition not found." });

            try
            {
                var report = await _screenService.GetVouchersAsync(ofrNo.Trim(), bothScreens: true);
                var ledger = await _screenService.GetJobLedgerAsync(ofrNo.Trim());
                return Json(new { success = true, vouchers = report.Vouchers, ledger = ledger.Ledger });
            }
            catch (Exception ex)
            {
                return ServerError(ex, "The voucher could not be loaded.");
            }
        }

        /// <summary>Printable report. type = voucher or ledger. ofrNos may hold several requisitions separated by commas.</summary>
        [HttpGet]
        public async Task<IActionResult> VoucherReport(string ofrNos, string type = "voucher", bool both = false)
        {
            if (string.IsNullOrWhiteSpace(ofrNos))
                return BadRequest("Select at least one requisition.");

            bool isLedger = string.Equals(type, "ledger", StringComparison.OrdinalIgnoreCase);
            var report = isLedger
                ? await _screenService.GetJobLedgerAsync(ofrNos)
                : await _screenService.GetVouchersAsync(ofrNos, both);

            if (report.Vouchers.Count == 0)
                return NotFound("No journal voucher found for the selected requisition.");

            ViewData["IsLedger"] = isLedger;
            return View("OfrVoucherReport", report);
        }
        #endregion

        #region Helpers
        protected async Task<IActionResult> GridAsync<T>(int draw, int pageNumber, int pageSize, string? searchTerm,
            string? sortColumn, string? sortOrder, bool approved, OfrGridFilterVM? filter = null)
        {
            try
            {
                var request = new PaginationRequest
                {
                    PageNumber = pageNumber,
                    PageSize = pageSize,
                    SearchTerm = searchTerm,
                    SortColumn = sortColumn,
                    SortOrder = sortOrder
                };
                var result = await _screenService.GetGridAsync<T>(request, approved, filter);
                return Ok(new { draw, data = result.Data, recordsTotal = result.TotalCount, recordsFiltered = result.FilteredCount });
            }
            catch (Exception ex)
            {
                return ServerError(ex, "The list could not be loaded.");
            }
        }

        private IActionResult ServerError(Exception ex, string message)
        {
            HttpContext.RequestServices.GetService<ILoggerFactory>()?
                .CreateLogger(GetType()).LogError(ex, "{Message}", message);
            return StatusCode(500, new { success = false, message });
        }
        #endregion
    }
}
