using GCTL.Core.ViewModels.CustomerJobPortal;
using GCTL.Service.CustomerJobPortal;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Logging;
using System;
using System.Globalization;
using System.Threading;
using System.Threading.Tasks;

namespace GCTL.UI.Core.Controllers
{
    public class CustomerJobPortalController : BaseController
    {
        private readonly ICustomerJobPortalService _portalService;
        private readonly ILogger<CustomerJobPortalController> _logger;

        public CustomerJobPortalController(
            ICustomerJobPortalService portalService,
            ILogger<CustomerJobPortalController> logger)
        {
            _portalService = portalService;
            _logger = logger;
        }

        [HttpGet("CustomerJobPortal")]
        [HttpGet("CustomerJobPortal/Pending")]
        public async Task<IActionResult> Pending(CancellationToken cancellationToken)
        {
            var vm = new PendingJobPageViewModel
            {
                Filter = new PendingJobFilterRequestDto
                {
                    FromDate = DateTime.Now.AddMonths(-3).ToString("dd/MM/yyyy"),
                    ToDate = DateTime.Now.ToString("dd/MM/yyyy"),
                    ShipmentStatus = "Pending",
                    PageNumber = 1,
                    PageSize = 10
                }
            };

            try
            {
                var (lockedCustomerId, lockedCustomerName) = await ResolveLoggedInCustomerAsync(cancellationToken);
                vm.LoggedInCustomerId = lockedCustomerId;
                vm.LoggedInCustomerName = lockedCustomerName;
                vm.Filter.CustomerId = lockedCustomerId;
                vm.Filter.ShipmentTypeId = "0001";

                // Run sequentially because underlying repositories share the scoped DbContext
                vm.Summary = await _portalService.GetPendingJobSummaryAsync(vm.Filter, cancellationToken);
                vm.PortTypes = await _portalService.GetPortTypesAsync(cancellationToken);
                vm.ShipmentTypes = await _portalService.GetShipmentTypesAsync(cancellationToken);
            }
            catch (Exception ex)
            {
                _logger.LogError(ex, "Error initializing CustomerJobPortal Pending view.");
            }

            return View("~/Views/CustomerJobPortal/Pending.cshtml", vm);
        }

        [HttpGet("CustomerJobPortal/GetPendingJobs")]
        public Task<IActionResult> GetPendingJobs([FromQuery] PendingJobFilterRequestDto filter, CancellationToken cancellationToken)
            => ExecuteGetPendingJobsAsync(filter, cancellationToken);

        [HttpPost("CustomerJobPortal/GetPendingJobs")]
        public Task<IActionResult> GetPendingJobsPost([FromBody] PendingJobFilterRequestDto filter, CancellationToken cancellationToken)
            => ExecuteGetPendingJobsAsync(filter, cancellationToken);

        [HttpGet("CustomerJobPortal/GetPendingJobSummary")]
        public async Task<IActionResult> GetPendingJobSummary([FromQuery] PendingJobFilterRequestDto filter, CancellationToken cancellationToken)
        {
            filter ??= new PendingJobFilterRequestDto();
            try
            {
                var (lockedCustomerId, _) = await ResolveLoggedInCustomerAsync(cancellationToken);
                if (!string.IsNullOrEmpty(lockedCustomerId))
                {
                    filter.CustomerId = lockedCustomerId;
                }

                var summary = await _portalService.GetPendingJobSummaryAsync(filter, cancellationToken);
                return Ok(new { success = true, data = summary });
            }
            catch (Exception ex)
            {
                _logger.LogError(ex, "Error loading Pending Job Summary.");
                return StatusCode(500, new { success = false, message = "Failed to load job summary." });
            }
        }

        [HttpGet("CustomerJobPortal/GetPortTypes")]
        public async Task<IActionResult> GetPortTypes(CancellationToken cancellationToken)
        {
            try
            {
                var data = await _portalService.GetPortTypesAsync(cancellationToken);
                return Ok(new { success = true, data });
            }
            catch (Exception ex)
            {
                _logger.LogError(ex, "Error loading port types.");
                return StatusCode(500, new { success = false, message = "Failed to load port types." });
            }
        }

        [HttpGet("CustomerJobPortal/GetShipmentTypes")]
        public async Task<IActionResult> GetShipmentTypes(CancellationToken cancellationToken)
        {
            try
            {
                var data = await _portalService.GetShipmentTypesAsync(cancellationToken);
                return Ok(new { success = true, data });
            }
            catch (Exception ex)
            {
                _logger.LogError(ex, "Error loading shipment types.");
                return StatusCode(500, new { success = false, message = "Failed to load shipment types." });
            }
        }

        [HttpGet("CustomerJobPortal/ExportPendingJobsExcel")]
        public async Task<IActionResult> ExportPendingJobsExcel([FromQuery] PendingJobFilterRequestDto filter, CancellationToken cancellationToken)
        {
            filter ??= new PendingJobFilterRequestDto();
            if (!TryValidateDateRange(filter, out var validationError))
            {
                return BadRequest(new { success = false, message = validationError });
            }

            try
            {
                var (lockedCustomerId, _) = await ResolveLoggedInCustomerAsync(cancellationToken);
                if (!string.IsNullOrEmpty(lockedCustomerId))
                {
                    filter.CustomerId = lockedCustomerId;
                }

                var bytes = await _portalService.GeneratePendingJobsExcelAsync(filter, cancellationToken);
                string fileName = $"Pending_Jobs_Report_{DateTime.Now:yyyyMMdd_HHmmss}.xlsx";
                return File(bytes, "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", fileName);
            }
            catch (Exception ex)
            {
                _logger.LogError(ex, "Error exporting Pending Jobs Excel.");
                return StatusCode(500, new { success = false, message = "Failed to generate Excel export." });
            }
        }

        [HttpGet("CustomerJobPortal/ExportPendingJobsPdf")]
        public async Task<IActionResult> ExportPendingJobsPdf([FromQuery] PendingJobFilterRequestDto filter, CancellationToken cancellationToken)
        {
            filter ??= new PendingJobFilterRequestDto();
            if (!TryValidateDateRange(filter, out var validationError))
            {
                return BadRequest(new { success = false, message = validationError });
            }

            try
            {
                var (lockedCustomerId, _) = await ResolveLoggedInCustomerAsync(cancellationToken);
                if (!string.IsNullOrEmpty(lockedCustomerId))
                {
                    filter.CustomerId = lockedCustomerId;
                }

                var bytes = await _portalService.GeneratePendingJobsPdfAsync(filter, cancellationToken);
                string fileName = $"Pending_Jobs_Report_{DateTime.Now:yyyyMMdd_HHmmss}.pdf";
                return File(bytes, "application/pdf", fileName);
            }
            catch (Exception ex)
            {
                _logger.LogError(ex, "Error exporting Pending Jobs PDF.");
                return StatusCode(500, new { success = false, message = "Failed to generate PDF export." });
            }
        }

        [HttpGet("CustomerJobPortal/PreviewPendingJobsExport")]
        public Task<IActionResult> PreviewPendingJobsExport([FromQuery] PendingJobFilterRequestDto filter, [FromQuery] string? format, CancellationToken cancellationToken)
            => ExecutePreviewAsync(filter, format, cancellationToken);

        [HttpPost("CustomerJobPortal/PreviewPendingJobsExport")]
        public Task<IActionResult> PreviewPendingJobsExportPost([FromBody] PendingJobFilterRequestDto filter, [FromQuery] string? format, CancellationToken cancellationToken)
            => ExecutePreviewAsync(filter, format, cancellationToken);

        private async Task<IActionResult> ExecuteGetPendingJobsAsync(PendingJobFilterRequestDto? filter, CancellationToken cancellationToken)
        {
            filter ??= new PendingJobFilterRequestDto();
            if (!TryValidateDateRange(filter, out var validationError))
            {
                return BadRequest(new { success = false, message = validationError });
            }

            try
            {
                var (lockedCustomerId, _) = await ResolveLoggedInCustomerAsync(cancellationToken);
                if (!string.IsNullOrEmpty(lockedCustomerId))
                {
                    filter.CustomerId = lockedCustomerId;
                }

                var paged = await _portalService.GetPendingJobsAsync(filter, cancellationToken);
                return Ok(new
                {
                    success = true,
                    data = paged.Items,
                    totalCount = paged.TotalCount,
                    pageNumber = paged.PageNumber,
                    pageSize = paged.PageSize,
                    totalPages = paged.TotalPages,
                    mode = paged.Mode
                });
            }
            catch (Exception ex)
            {
                _logger.LogError(ex, "Error loading pending jobs.");
                return StatusCode(500, new { success = false, message = "Failed to load pending jobs." });
            }
        }

        private async Task<IActionResult> ExecutePreviewAsync(PendingJobFilterRequestDto? filter, string? format, CancellationToken cancellationToken)
        {
            filter ??= new PendingJobFilterRequestDto();
            if (!TryValidateDateRange(filter, out var validationError))
            {
                return BadRequest(new { success = false, message = validationError });
            }

            try
            {
                var (lockedCustomerId, _) = await ResolveLoggedInCustomerAsync(cancellationToken);
                if (!string.IsNullOrEmpty(lockedCustomerId))
                {
                    filter.CustomerId = lockedCustomerId;
                }

                var preview = await _portalService.GetPendingJobPreviewAsync(filter, format ?? "Excel", cancellationToken);
                return Ok(new { success = true, data = preview });
            }
            catch (Exception ex)
            {
                _logger.LogError(ex, "Error generating export preview.");
                return StatusCode(500, new { success = false, message = "Failed to load export preview." });
            }
        }

        private async Task<(string CustomerId, string CustomerName)> ResolveLoggedInCustomerAsync(CancellationToken cancellationToken)
        {
            var username = LoginInfo?.Username;
            if (string.IsNullOrWhiteSpace(username))
                return (string.Empty, string.Empty);

            var userEntity = await DbContext.CoreUserInfos
                .AsNoTracking()
                .FirstOrDefaultAsync(u => u.Username == username, cancellationToken);

            var custId = (userEntity?.CustomerId ?? string.Empty).Trim();
            if (string.IsNullOrEmpty(custId))
                return (string.Empty, string.Empty);

            var custName = await DbContext.SalesCustomers
                .AsNoTracking()
                .Where(c => c.CustomerId == custId)
                .Select(c => c.CustomerName)
                .FirstOrDefaultAsync(cancellationToken);

            return (custId, (custName ?? custId).Trim());
        }

        private static bool TryValidateDateRange(PendingJobFilterRequestDto filter, out string error)
        {
            error = string.Empty;
            bool hasFrom = !string.IsNullOrWhiteSpace(filter.FromDate);
            bool hasTo = !string.IsNullOrWhiteSpace(filter.ToDate);

            if (hasFrom != hasTo)
            {
                error = "Please provide both From Date and To Date.";
                return false;
            }

            if (hasFrom && hasTo)
            {
                var formats = new[] { "dd/MM/yyyy", "yyyy-MM-dd", "MM/dd/yyyy", "dd-MM-yyyy" };
                bool okFrom = DateTime.TryParseExact(filter.FromDate!.Trim(), formats, CultureInfo.InvariantCulture, DateTimeStyles.None, out var fromDt)
                           || DateTime.TryParse(filter.FromDate!.Trim(), CultureInfo.InvariantCulture, DateTimeStyles.None, out fromDt);
                bool okTo = DateTime.TryParseExact(filter.ToDate!.Trim(), formats, CultureInfo.InvariantCulture, DateTimeStyles.None, out var toDt)
                         || DateTime.TryParse(filter.ToDate!.Trim(), CultureInfo.InvariantCulture, DateTimeStyles.None, out toDt);

                if (!okFrom || !okTo)
                {
                    error = "Invalid date format. Please use DD/MM/YYYY.";
                    return false;
                }

                if (fromDt.Date > toDt.Date)
                {
                    error = "From Date cannot be greater than To Date.";
                    return false;
                }
            }

            return true;
        }
    }
}
