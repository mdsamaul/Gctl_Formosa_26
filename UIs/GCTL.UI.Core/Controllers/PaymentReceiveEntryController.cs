using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using GCTL.Core.Data;
using GCTL.Core.DataTables;
using GCTL.Core.Helpers;
using GCTL.Core.ViewModels.PaymentReceiveEntry;
using GCTL.Data.Models;
using GCTL.Service.PaymentReceiveEntry;
using GCTL.UI.Core.ViewModels.PaymentReceiveEntry;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.Rendering;
using Microsoft.EntityFrameworkCore;

namespace GCTL.UI.Core.Controllers
{
    public class PaymentReceiveEntryController : BaseController
    {
        private readonly IPaymentReceiveEntryService _paymentReceiveService;
        private readonly IPaymentReceiveJournalService _journalService;
        private readonly IRepository<SalesDefPaymentType> _paymentTypeRepository;
        private readonly IRepository<SalesDefPaymentMode> _paymentModeRepository;
        private readonly IRepository<HrmEmployee> _employeeRepository;

        public PaymentReceiveEntryController(
            IPaymentReceiveEntryService paymentReceiveService,
            IPaymentReceiveJournalService journalService,
            IRepository<SalesDefPaymentType> paymentTypeRepository,
            IRepository<SalesDefPaymentMode> paymentModeRepository,
            IRepository<HrmEmployee> employeeRepository)
        {
            _paymentReceiveService = paymentReceiveService;
            _journalService = journalService;
            _paymentTypeRepository = paymentTypeRepository;
            _paymentModeRepository = paymentModeRepository;
            _employeeRepository = employeeRepository;
        }

        #region Index
        public async Task<IActionResult> Index()
        {
            var hasPermission = await _paymentReceiveService.PagePermissionAsync(LoginInfo?.AccessCode ?? string.Empty);
            if (!hasPermission)
            {
                return RedirectToAction("Login", "Accounts");
            }

            var model = new PaymentReceiveEntryPageViewModel
            {
                PageUrl = Url.Action(nameof(Index))
            };

            try
            {
                await PopulateDropdownsAsync();

                model.Setup = new PaymentReceiveEntrySetupViewModel
                {
                    PaymentReceiveDate = DateTime.Now,
                    PaymentTypeId = "01",
                    PaymentModeCode = "001",
                    MrDate = DateTime.Now,
                    CreationDate = DateTime.Now.ToString("dd/MM/yyyy")
                };
            }
            catch (Exception ex)
            {
                model.Setup = new PaymentReceiveEntrySetupViewModel();
                Console.WriteLine($"Error in Index: {ex.Message}");
            }

            if (Request.Headers["X-Requested-With"] == "XMLHttpRequest")
            {
                return PartialView(model);
            }

            return View(model);
        }
        #endregion

        #region Setup (GET Partial)
        public async Task<IActionResult> Setup(string? id)
        {
            var model = new PaymentReceiveEntrySetupViewModel();

            if (!string.IsNullOrEmpty(id))
            {
                model = await _paymentReceiveService.GetByIdAsync(id);
                if (model == null)
                {
                    return NotFound();
                }
            }
            else
            {
                model.PaymentReceiveDate = DateTime.Now;
                model.MrDate = DateTime.Now;
                model.PaymentTypeId = "01";
                model.PaymentModeCode = "001";
                model.CreationDate = DateTime.Now.ToString("dd/MM/yyyy");
            }

            await PopulateDropdownsAsync(model.PaymentTypeId, model.PaymentModeCode, model.Receivedby);

            return PartialView($"_{nameof(Setup)}", model);
        }
        #endregion

        #region Setup (POST Save/Update)
        [HttpPost]
        [ValidateAntiForgeryToken]
        public async Task<IActionResult> Setup(PaymentReceiveEntrySetupViewModel modelVM)
        {
            try
            {
                if (string.IsNullOrWhiteSpace(modelVM.CustomerId))
                {
                    return Json(new { isSuccess = false, message = "Please select a Customer from the list." });
                }

                if (modelVM.Amount == null || modelVM.Amount <= 0)
                {
                    return Json(new { isSuccess = false, message = "Please enter a valid Payment Amount." });
                }

                if (Request.Form.ContainsKey("AITInvoiceNo"))
                {
                    var aitInvoices = Request.Form["AITInvoiceNo"];
                    if (aitInvoices.Count > 0)
                    {
                        var joined = string.Join(", ", aitInvoices.Where(s => !string.IsNullOrWhiteSpace(s)));
                        if (!string.IsNullOrWhiteSpace(joined))
                        {
                            modelVM.AITInvoiceNo = joined;
                        }
                    }
                }

                modelVM.ToAudit(LoginInfo, (modelVM.Tc ?? 0) > 0);
                modelVM.CompanyCode = LoginInfo?.CompanyCode ?? "001";
                modelVM.EmployeeId = LoginInfo?.EmployeeId;

                bool isUpdate = modelVM.Tc > 0;     // numbers are given when saving, so only an opened payment is an update

                var accessCode = LoginInfo?.AccessCode ?? string.Empty;
                bool allowed = isUpdate ? await _paymentReceiveService.UpdatePermissionAsync(accessCode) : await _paymentReceiveService.SavePermissionAsync(accessCode);
                if (!allowed)
                    return Json(new { isSuccess = false, message = isUpdate ? "You have no access to update." : "You have no access to save.", noSavePermission = !isUpdate, noUpdatePermission = isUpdate });

                if (modelVM.AITChallanFile != null && modelVM.AITChallanFile.Length > 0)
                {
                    try
                    {
                        var env = HttpContext.RequestServices.GetService<Microsoft.AspNetCore.Hosting.IWebHostEnvironment>();
                        var webRoot = env?.WebRootPath ?? System.IO.Path.Combine(System.IO.Directory.GetCurrentDirectory(), "wwwroot");
                        var uploadFolder = System.IO.Path.Combine(webRoot, "uploads", "aitchallans");
                        if (!System.IO.Directory.Exists(uploadFolder))
                        {
                            System.IO.Directory.CreateDirectory(uploadFolder);
                        }

                        var ext = System.IO.Path.GetExtension(modelVM.AITChallanFile.FileName);
                        var fileName = $"AIT_{DateTime.Now:yyyyMMddHHmmssfff}{ext}";
                        var filePath = System.IO.Path.Combine(uploadFolder, fileName);
                        using (var stream = new System.IO.FileStream(filePath, System.IO.FileMode.Create))
                        {
                            await modelVM.AITChallanFile.CopyToAsync(stream);
                        }
                        modelVM.AITChallanUpload = $"/uploads/aitchallans/{fileName}";
                    }
                    catch (Exception ex)
                    {
                        Console.WriteLine($"Error uploading AIT Challan: {ex.Message}");
                    }
                }

                modelVM.Lip ??= HttpContext.Connection.RemoteIpAddress?.ToString();
                modelVM.CompanyCode = string.IsNullOrWhiteSpace(LoginInfo?.CompanyCode) ? "001" : LoginInfo.CompanyCode;

                /* payment, bill allocation, voucher and narration are saved together in one stored procedure */
                var result = await _paymentReceiveService.SaveAsync(modelVM);
                return Json(new { isSuccess = result.Success, message = result.Message, lastCode = result.ReferenceNo, voucherNo = result.VoucherNo });
            }
            catch (Exception ex)
            {
                Console.WriteLine($"Error in Setup POST: {ex.Message}");
                return Json(new { isSuccess = false, message = ex.Message });
            }
        }
        #endregion

        #region Journal Preview & Validation
        [HttpPost]
        public async Task<IActionResult> PreviewJournal([FromBody] PaymentReceiveEntrySetupViewModel model)
        {
            try
            {
                if (model == null)
                {
                    return Json(new { success = false, message = "Payment data cannot be empty." });
                }

                return Json(await _paymentReceiveService.PreviewJournalAsync(model));
            }
            catch (Exception ex)
            {
                return Json(new { success = false, message = ex.Message });
            }
        }
        #endregion

        #region Grids (usp_PaymentReceive_GetGrid)
        [HttpGet]
        public async Task<IActionResult> GetCustomerList(int? draw, int pageNumber = 1, int pageSize = 5, string? searchTerm = null, string? sortColumn = null, string? sortOrder = null, string? customerId = null)
        {
            var page = await _paymentReceiveService.GetCustomersAsync(ToRequest(pageNumber, pageSize, searchTerm, sortColumn, sortOrder), customerId);
            return Json(new { draw, data = page.Data, recordsTotal = page.TotalCount, recordsFiltered = page.FilteredCount });
        }

        [HttpGet]
        public async Task<IActionResult> GetDueInvoices(int? draw, string? customerId, string? paymentId = null, int pageNumber = 1, int pageSize = 10, string? searchTerm = null)
        {
            var page = string.IsNullOrWhiteSpace(customerId)
                ? new DueInvoicePage()
                : await _paymentReceiveService.GetDueInvoicesAsync(ToRequest(pageNumber, pageSize, searchTerm, null, null), customerId, paymentId);
            return Json(new { draw, data = page.Data, recordsTotal = page.TotalCount, recordsFiltered = page.FilteredCount, totalAmount = page.TotalAmount, totalDue = page.TotalDue });
        }

        [HttpGet]
        public async Task<IActionResult> SearchPaymentReceived(int? draw, int pageNumber = 1, int pageSize = 10, string? searchTerm = null, string? sortColumn = null, string? sortOrder = null,
            string? fromDate = null, string? toDate = null, string? customerId = null)
        {
            var page = await _paymentReceiveService.GetPaymentsAsync(ToRequest(pageNumber, pageSize, searchTerm, sortColumn, sortOrder), fromDate, toDate, customerId);
            return Json(new { draw, data = page.Data, recordsTotal = page.TotalCount, recordsFiltered = page.FilteredCount });
        }

        private static PaginationRequest ToRequest(int pageNumber, int pageSize, string? searchTerm, string? sortColumn, string? sortOrder) =>
            new() { PageNumber = pageNumber, PageSize = pageSize, SearchTerm = searchTerm, SortColumn = sortColumn, SortOrder = sortOrder };
        #endregion

        #region JV view, Voucher Report and bill ledger
        [HttpGet]
        public async Task<IActionResult> JournalView(string key)
        {
            var report = await _paymentReceiveService.GetVouchersAsync(new[] { key });
            if (report.Vouchers.Count == 0)
                return Json(new { success = false, message = "This payment has no voucher. Open the payment and save it again to post it." });

            var ledger = await _paymentReceiveService.GetVouchersAsync(new[] { key }, ledger: true);
            return Json(new { success = true, vouchers = report.Vouchers, ledger = ledger.Ledger });
        }

        /// <summary>Printable vouchers of one or more payments, or the ledger of their bills.</summary>
        [HttpGet]
        public async Task<IActionResult> VoucherReport(string keys, string? type = null)
        {
            bool ledger = type == "ledger";
            var report = await _paymentReceiveService.GetVouchersAsync((keys ?? "").Split('|', StringSplitOptions.RemoveEmptyEntries), ledger);
            if (report.Vouchers.Count == 0)
                return NotFound("No voucher found.");

            ViewData["IsLedger"] = ledger;
            ViewData["LedgerTitle"] = "Bill Ledger";
            return View("OfrVoucherReport", report);
        }

        /// <summary>Export, Excel: the vouchers of the selected records, one sheet each.</summary>
        [HttpGet]
        public async Task<IActionResult> VoucherExcel(string keys)
        {
            var report = await _paymentReceiveService.GetVouchersAsync((keys ?? "").Split('|', StringSplitOptions.RemoveEmptyEntries), false);
            if (report.Vouchers.Count == 0)
                return NotFound("No voucher found.");

            return File(GCTL.Service.Finance.AccountPosting.VoucherExcel.Build(report), GCTL.Service.Finance.AccountPosting.VoucherExcel.ContentType, $"Vouchers_{DateTime.Now:yyyyMMdd_HHmm}.xlsx");
        }
        #endregion

        #region Payment History Summary (Prc_Api_PaymentHistorySummery)
        [HttpGet]
        public async Task<IActionResult> GetPaymentHistorySummary(string customerCode)
        {
            try
            {
                var summary = await _paymentReceiveService.GetPaymentHistorySummaryAsync(customerCode);
                return Json(summary);
            }
            catch (Exception ex)
            {
                return StatusCode(500, ex.Message);
            }
        }
        #endregion

        #region Payment List (Prc_Api_PaymentList)
        [HttpGet]
        public async Task<IActionResult> GetPaymentList(string customerCode, string? fromDate, string? toDate, int pageIndex = 1, int pageSize = 10)
        {
            try
            {
                DateTime dtFrom = DateTime.Now.AddYears(-5);
                DateTime dtTo = DateTime.Now.AddYears(1);

                if (!string.IsNullOrWhiteSpace(fromDate) && DateTime.TryParse(fromDate, out var f))
                    dtFrom = f;
                if (!string.IsNullOrWhiteSpace(toDate) && DateTime.TryParse(toDate, out var t))
                    dtTo = t;

                var list = await _paymentReceiveService.GetPaymentListAsync(customerCode, dtFrom, dtTo, pageIndex, pageSize);
                return Json(new { data = list });
            }
            catch (Exception ex)
            {
                return StatusCode(500, ex.Message);
            }
        }
        #endregion

        #region GetById
        [HttpGet]
        public async Task<IActionResult> GetById(string code)
        {
            var result = await _paymentReceiveService.GetByIdAsync(code);
            if (result != null && !string.IsNullOrWhiteSpace(result.PaymentReceiveId))
            {
                result.VoucherNo = await _journalService.GetVoucherNoByPaymentReceiveIdAsync(result.PaymentReceiveId);
            }
            return Json(result);
        }
        #endregion

        #region Delete
        [HttpPost]
        public async Task<IActionResult> Delete([FromBody] List<string> ids)
        {
            if (ids == null || ids.Count == 0)
            {
                return BadRequest(new { success = false, message = "No IDs provided for delete." });
            }

            var hasPermission = await _paymentReceiveService.DeletePermissionAsync(LoginInfo?.AccessCode ?? string.Empty);
            if (!hasPermission)
            {
                return Json(new { success = false, message = "You have no access." });
            }

            var result = await _paymentReceiveService.DeleteAsync(ids, LoginInfo);
            return Json(new { success = result.Success, message = result.Message });
        }
        #endregion

        #region Cash / Bank Accounts Dropdown
        [HttpGet]
        public async Task<IActionResult> GetCashBankAccounts(string? paymentModeCode)
        {
            try
            {
                var accounts = await _journalService.GetCashBankAccountsAsync(paymentModeCode);
                return Json(new { success = true, data = accounts });
            }
            catch (Exception ex)
            {
                return Json(new { success = false, message = ex.Message });
            }
        }
        #endregion

        #region Helper Dropdowns
        private async Task PopulateDropdownsAsync(string? paymentTypeId = null, string? paymentModeCode = null, string? employeeId = null)
        {
            var paymentTypes = await _paymentTypeRepository.All().AsNoTracking()
                .OrderBy(p => p.PaymentTypeId)
                .Select(p => new { id = p.PaymentTypeId, name = p.PaymentType })
                .ToListAsync();

            var paymentModes = await _paymentModeRepository.All().AsNoTracking()
                .OrderBy(p => p.PaymentModeId)
                .Select(p => new { id = p.PaymentModeId, name = p.PaymentModeName })
                .ToListAsync();

            var employees = await _employeeRepository.All().AsNoTracking()
                .OrderBy(e => e.FirstName)
                .Select(e => new { id = e.EmployeeId, name = (e.FirstName + " " + (e.LastName ?? "")).Trim() })
                .ToListAsync();

            ViewBag.PaymentTypes = new SelectList(paymentTypes, "id", "name", paymentTypeId ?? "01");
            ViewBag.PaymentModes = new SelectList(paymentModes, "id", "name", paymentModeCode ?? "001");
            ViewBag.Employees = new SelectList(employees, "id", "name", employeeId);

            var cashAccounts = await _journalService.GetCashBankAccountsAsync("001");
            var bankAccounts = await _journalService.GetCashBankAccountsAsync("002");
            ViewBag.CashAccounts = new SelectList(cashAccounts, "Code", "Name");
            ViewBag.BankAccounts = new SelectList(bankAccounts, "Code", "Name");
        }
        #endregion
    }
}
