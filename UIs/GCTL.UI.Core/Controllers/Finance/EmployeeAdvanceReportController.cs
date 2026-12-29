using System;
using System.Threading.Tasks;
using GCTL.Core.ViewModels.Finance.EmployeeAdvanceReport;
using GCTL.Service.Finance.EmployeeAdvanceReport;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;

namespace GCTL.UI.Core.Controllers.Finance
{
    [Authorize]
    public class EmployeeAdvanceReportController : BaseController
    {
        private readonly IEmployeeAdvanceReportService _reportService;

        public EmployeeAdvanceReportController(IEmployeeAdvanceReportService reportService)
            : base()
        {
            _reportService = reportService;
        }

        [HttpGet]
        [Route("EmployeeAdvanceReport")]
        [Route("EmployeeAdvanceReport/Index")]
        public async Task<IActionResult> Index()
        {
            ViewBag.Companies = await _reportService.GetCompaniesAsync();
            ViewBag.Branches = await _reportService.GetBranchesAsync();
            ViewBag.Employees = await _reportService.GetEmployeeAdvanceAccountsAsync();
            return View();
        }

        [HttpGet]
        [Route("EmployeeAdvanceReport/GetReport")]
        public async Task<IActionResult> GetReport(EmployeeAdvanceReportFilterVM filter)
        {
            try
            {
                var report = await _reportService.GetReportAsync(filter);
                return Json(new { success = true, data = report });
            }
            catch (Exception ex)
            {
                return Json(new { success = false, message = ex.Message });
            }
        }

        [HttpGet]
        [Route("EmployeeAdvanceReport/GetBranches")]
        public async Task<IActionResult> GetBranches(string? companyCode)
        {
            var branches = await _reportService.GetBranchesAsync(companyCode);
            return Json(branches);
        }

        [HttpGet]
        [Route("EmployeeAdvanceReport/GetVoucherDetails")]
        public async Task<IActionResult> GetVoucherDetails(string voucherNo)
        {
            try
            {
                if (string.IsNullOrWhiteSpace(voucherNo))
                    return Json(new { success = false, message = "Voucher No is required." });

                var data = await _reportService.GetVoucherDetailsAsync(voucherNo);
                if (data == null)
                    return Json(new { success = false, message = "Voucher not found." });

                return Json(new { success = true, data });
            }
            catch (Exception ex)
            {
                return Json(new { success = false, message = ex.Message });
            }
        }

        [HttpGet]
        [Route("EmployeeAdvanceReport/GetOfrDetails")]
        public async Task<IActionResult> GetOfrDetails(string ofrNo)
        {
            try
            {
                if (string.IsNullOrWhiteSpace(ofrNo))
                    return Json(new { success = false, message = "OFR No is required." });

                var data = await _reportService.GetOfrDetailsAsync(ofrNo);
                if (data == null)
                    return Json(new { success = false, message = "OFR not found." });

                return Json(new { success = true, data });
            }
            catch (Exception ex)
            {
                return Json(new { success = false, message = ex.Message });
            }
        }

        [HttpGet]
        [HttpPost]
        [Route("EmployeeAdvanceReport/ExportExcel")]
        public async Task<IActionResult> ExportExcel(EmployeeAdvanceReportFilterVM filter)
        {
            try
            {
                filter ??= new EmployeeAdvanceReportFilterVM();
                var fileBytes = await _reportService.ExportExcelAsync(filter);
                var emp = string.IsNullOrWhiteSpace(filter.EmployeeAccCode) || filter.EmployeeAccCode == "All"
                    ? "AllEmployees"
                    : filter.EmployeeAccCode;
                var fileName = $"EmployeeAdvanceReport_{emp}_{DateTime.Now:yyyyMMdd}.xlsx";
                return File(fileBytes, "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", fileName);
            }
            catch (Exception ex)
            {
                return BadRequest("Failed to export Excel: " + ex.Message);
            }
        }

        [HttpGet]
        [HttpPost]
        [Route("EmployeeAdvanceReport/ExportPdf")]
        public async Task<IActionResult> ExportPdf(EmployeeAdvanceReportFilterVM filter, bool preview = false)
        {
            try
            {
                filter ??= new EmployeeAdvanceReportFilterVM();
                var fileBytes = await _reportService.GeneratePdfAsync(filter);
                var emp = string.IsNullOrWhiteSpace(filter.EmployeeAccCode) || filter.EmployeeAccCode == "All"
                    ? "AllEmployees"
                    : filter.EmployeeAccCode;
                var fileName = $"EmployeeAdvanceReport_{emp}_{DateTime.Now:yyyyMMdd}.pdf";

                if (preview)
                {
                    Response.Headers["Content-Disposition"] = $"inline; filename=\"{fileName}\"";
                    return File(fileBytes, "application/pdf");
                }

                return File(fileBytes, "application/pdf", fileName);
            }
            catch (Exception ex)
            {
                return BadRequest("Failed to export PDF: " + ex.Message);
            }
        }
    }
}
