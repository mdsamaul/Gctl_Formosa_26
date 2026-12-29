using ClosedXML.Excel;
using GCTL.Core.ViewModels.Common;
using GCTL.Core.ViewModels.CustomerJobPortal;
using GCTL.Data.Context;
using GCTL.Service.CustomerRelationshipManagement.AddSalesCustomer;
using GCTL.Service.PortType;
using GCTL.Service.ShipmentMode;
using Microsoft.AspNetCore.Hosting;
using Microsoft.Data.SqlClient;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Caching.Memory;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.Logging;
using QuestPDF.Fluent;
using QuestPDF.Helpers;
using QuestPDF.Infrastructure;
using System;
using System.Collections.Generic;
using System.Data;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace GCTL.Service.CustomerJobPortal
{
    public class CustomerJobPortalService : ICustomerJobPortalService
    {
        private readonly string _connectionString;
        private readonly ILogger<CustomerJobPortalService> _logger;
        private readonly IWebHostEnvironment? _webHostEnvironment;
        private readonly IPortTypeService _portTypeService;
        private readonly IShipmentMode _shipmentMode;
        private readonly ISalesCustomerService _customerService;
        private readonly GctlHrmContext _dbContext;
        private readonly IMemoryCache? _cache;

        private const int SqlTimeoutSeconds = 120;
        private static readonly TimeSpan SpCacheDuration = TimeSpan.FromMinutes(1);

        // Company Header & Footer constants (from Formosa Portal & Exports)
        private const string CompanyName = "Formosa Logistics Limited";
        private const string HeaderAddress = "Assign Foara (Level-1), House No:04, Road No:06, Sector:01, Uttara, Dhaka - 1230.";
        private const string HeaderTel = "Tel: +8801709995655, +8801713146091.";
        private const string HeaderEmail = "Email: info@formosalogisticsltd.com";
        private const string FooterHeadOffice = "HEAD OFFICE: TCB BHABAN (9TH FLOOR) 1 Kawran Bazar, Dhaka, Bangladesh | E-mail: info@baygroupco.com | Website: baygroupco.com";
        private const string FooterLogisticsHub = "LOGISTICS HUB: Assign Foara (Level-1), House No:04, Road No:06, Sector:01, Uttara, Dhaka - 1230.";
        private const string FooterChittagongOffice = "CHITTAGONG OFFICE: Masud Building (4th Floor), 522, SK Mujib Road, Agrabad, Chittagong - 4100";

        public CustomerJobPortalService(
            IConfiguration configuration,
            ILogger<CustomerJobPortalService> logger,
            IPortTypeService portTypeService,
            IShipmentMode shipmentMode,
            ISalesCustomerService customerService,
            GctlHrmContext dbContext,
            IWebHostEnvironment? webHostEnvironment = null,
            IMemoryCache? cache = null)
        {
            _connectionString = configuration.GetConnectionString("connection") ?? string.Empty;
            _logger = logger;
            _portTypeService = portTypeService;
            _shipmentMode = shipmentMode;
            _customerService = customerService;
            _dbContext = dbContext;
            _webHostEnvironment = webHostEnvironment;
            _cache = cache;
        }

        public async Task<PendingJobPagedResultDto> GetPendingJobsAsync(PendingJobFilterRequestDto filter, CancellationToken cancellationToken = default)
        {
            filter ??= new PendingJobFilterRequestDto();
            int pageNumber = filter.PageNumber < 1 ? 1 : filter.PageNumber;
            int pageSize = filter.PageSize < 1 ? 10 : Math.Min(filter.PageSize, 500);

            bool isSea = await ResolveIsSeaModeAsync(filter, cancellationToken);
            string mode = isSea ? "Sea" : "Air";

            if (string.IsNullOrWhiteSpace(_connectionString))
            {
                return new PendingJobPagedResultDto { PageNumber = pageNumber, PageSize = pageSize, Mode = mode };
            }

            var (dateUse, fromDate, toDate) = ParseDates(filter.FromDate, filter.ToDate);
            string customerId = (filter.CustomerId ?? string.Empty).Trim();
            string portTypeId = (filter.PortTypeId ?? string.Empty).Trim();
            string shipmentTypeId = (filter.ShipmentTypeId ?? string.Empty).Trim();
            string shipmentStatus = (filter.ShipmentStatus ?? "Pending").Trim();
            string searchTerm = (filter.SearchTerm ?? string.Empty).Trim();

            string cacheKey = $"CJP_Paged|{mode}|{dateUse}|{fromDate:yyyyMMdd}|{toDate:yyyyMMdd}|{customerId}|{portTypeId}|{shipmentTypeId}|{shipmentStatus}|{searchTerm}|{pageNumber}|{pageSize}";

            if (_cache != null && _cache.TryGetValue(cacheKey, out PendingJobPagedResultDto? cached) && cached != null)
            {
                return cached;
            }

            var (items, totalCount) = await ExecutePagedSpAsync(
                dateUse, fromDate, toDate, customerId, portTypeId, shipmentTypeId,
                shipmentStatus, mode, searchTerm, pageNumber, pageSize, cancellationToken);

            var result = new PendingJobPagedResultDto
            {
                Items = items,
                TotalCount = totalCount,
                PageNumber = pageNumber,
                PageSize = pageSize,
                Mode = mode
            };

            _cache?.Set(cacheKey, result, SpCacheDuration);
            return result;
        }

        private async Task<(List<PendingJobItemDto> Items, int TotalCount)> ExecutePagedSpAsync(
            string dateUse,
            DateTime? fromDate,
            DateTime? toDate,
            string customerId,
            string portTypeId,
            string shipmentTypeId,
            string shipmentStatus,
            string mode,
            string searchTerm,
            int pageNumber,
            int pageSize,
            CancellationToken cancellationToken)
        {
            var items = new List<PendingJobItemDto>();
            int totalCount = 0;

            await using var conn = new SqlConnection(_connectionString);
            await conn.OpenAsync(cancellationToken);

            await using var cmd = new SqlCommand("dbo.Proc_CustomerJobPortal_GetJobsPaged", conn)
            {
                CommandType = CommandType.StoredProcedure,
                CommandTimeout = SqlTimeoutSeconds
            };

            cmd.Parameters.Add(new SqlParameter("@DateUse", SqlDbType.NVarChar, 10) { Value = dateUse });
            cmd.Parameters.Add(new SqlParameter("@FromDate", SqlDbType.DateTime) { Value = (object?)fromDate ?? DBNull.Value });
            cmd.Parameters.Add(new SqlParameter("@ToDate", SqlDbType.DateTime) { Value = (object?)toDate ?? DBNull.Value });
            cmd.Parameters.Add(new SqlParameter("@CustomerId", SqlDbType.NVarChar, 50) { Value = customerId });
            cmd.Parameters.Add(new SqlParameter("@PortTypeId", SqlDbType.NVarChar, -1) { Value = portTypeId });
            cmd.Parameters.Add(new SqlParameter("@ShipmentTypeId", SqlDbType.NVarChar, -1) { Value = shipmentTypeId });
            cmd.Parameters.Add(new SqlParameter("@ShipmentStatus", SqlDbType.NVarChar, 50) { Value = shipmentStatus });
            cmd.Parameters.Add(new SqlParameter("@Mode", SqlDbType.NVarChar, 10) { Value = mode });
            cmd.Parameters.Add(new SqlParameter("@SearchTerm", SqlDbType.NVarChar, 200) { Value = searchTerm });
            cmd.Parameters.Add(new SqlParameter("@PageNumber", SqlDbType.Int) { Value = pageNumber });
            cmd.Parameters.Add(new SqlParameter("@PageSize", SqlDbType.Int) { Value = pageSize });

            await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
            if (reader.FieldCount == 0)
            {
                return (items, totalCount);
            }

            int ordSl = GetOrdinal(reader, "sl");
            int ordTotalCount = GetOrdinal(reader, "TotalCount");
            int ordJobNo = GetOrdinal(reader, "JobNo");
            int ordJobDate = GetOrdinal(reader, "JobDate");
            int ordExpenseType = GetOrdinal(reader, "ExpenseType");
            int ordPortName = GetOrdinal(reader, "PortName");
            int ordDocReceivedDate = GetOrdinal(reader, "DocReceivedDate");
            int ordInvoiceNo = GetOrdinal(reader, "InvoiceNo");
            int ordInvoiceValue = GetOrdinal(reader, "InvoiceValue");
            int ordCurrencySymbol = GetOrdinal(reader, "CurrencySymbol");
            int ordCurrencyName = GetOrdinal(reader, "CurrencyName");
            int ordCurrencyId = GetOrdinal(reader, "CurrencyId");
            int ordMaterial = GetOrdinal(reader, "MaterialNamePkgsQty");
            int ordContainerPkgs = GetOrdinal(reader, "ContainerPkgs");
            int ordExpress = GetOrdinal(reader, "ExpressNameCountry");
            int ordShipper = GetOrdinal(reader, "Shipper");
            int ordLcNo = GetOrdinal(reader, "LcNo");
            int ordHawbNo = GetOrdinal(reader, "HawbNo");
            int ordMawbNo = GetOrdinal(reader, "MawbNo");
            int ordBillNo = GetOrdinal(reader, "BillNo");
            int ordStatus = GetOrdinal(reader, "ShipmentStatus");
            int ordEtdDate = GetOrdinal(reader, "EtdDate");
            int ordFlightArr = GetOrdinal(reader, "FlightActualDeliveryDate");
            int ordArrNotice = GetOrdinal(reader, "ArrivalNoticeRcvdExpressDate");
            int ordDocsBankSign = GetOrdinal(reader, "DocsBankSignDate");
            int ordBeNo = GetOrdinal(reader, "BeNo");
            int ordBeDate = GetOrdinal(reader, "BeDate");
            int ordActualDelivery = GetOrdinal(reader, "ActualDeliveryDate");
            int ordFinalIgm = GetOrdinal(reader, "FinalIgmRecDt");
            int ordShipArrived = GetOrdinal(reader, "ShipArrivedDate");
            int ordDischarge = GetOrdinal(reader, "DischargeDate");
            int ordEstDel = GetOrdinal(reader, "EstimatedDeliveryDate");
            int ordRemarks = GetOrdinal(reader, "Remarks");
            int ordTerm = GetOrdinal(reader, "Term");
            int ordVessel = GetOrdinal(reader, "VesselName");
            int ordContainerNo = GetOrdinal(reader, "ContainerNo");
            int ordForwarder = GetOrdinal(reader, "FreightForwarder");
            int ordCustomerId = GetOrdinal(reader, "CustomerID");
            int ordCustomerName = GetOrdinal(reader, "CustomerName");

            while (await reader.ReadAsync(cancellationToken))
            {
                if (totalCount == 0 && ordTotalCount >= 0 && !reader.IsDBNull(ordTotalCount))
                {
                    totalCount = Convert.ToInt32(reader.GetValue(ordTotalCount));
                }

                var sym = ReadString(reader, ordCurrencySymbol);
                var cname = ReadString(reader, ordCurrencyName);

                items.Add(new PendingJobItemDto
                {
                    Sl = GetLong(reader, ordSl),
                    JobNo = ReadString(reader, ordJobNo),
                    JobDate = ReadString(reader, ordJobDate),
                    ExpenseType = ReadString(reader, ordExpenseType),
                    PortName = ReadString(reader, ordPortName),
                    DocReceivedDate = ReadString(reader, ordDocReceivedDate),
                    InvoiceNo = ReadString(reader, ordInvoiceNo),
                    InvoiceValue = ReadDecimal(reader, ordInvoiceValue),
                    CurrencySymbol = string.IsNullOrWhiteSpace(sym) ? "$" : sym,
                    CurrencyName = string.IsNullOrWhiteSpace(cname) ? "USD" : cname,
                    CurrencyId = ReadString(reader, ordCurrencyId),
                    MaterialNamePkgsQty = ReadString(reader, ordMaterial),
                    ContainerPkgs = ReadString(reader, ordContainerPkgs),
                    ExpressNameCountry = ReadString(reader, ordExpress),
                    Shipper = ReadString(reader, ordShipper),
                    LcNo = ReadString(reader, ordLcNo),
                    HawbNo = ReadString(reader, ordHawbNo),
                    MawbNo = ReadString(reader, ordMawbNo),
                    BillNo = ReadString(reader, ordBillNo),
                    ShipmentStatus = ReadString(reader, ordStatus),
                    EtdDate = ReadString(reader, ordEtdDate),
                    FlightActualDeliveryDate = ReadString(reader, ordFlightArr),
                    ArrivalNoticeRcvdExpressDate = ReadString(reader, ordArrNotice),
                    DocsBankSignDate = ReadString(reader, ordDocsBankSign),
                    BeNo = ReadString(reader, ordBeNo),
                    BeDate = ReadString(reader, ordBeDate),
                    ActualDeliveryDate = ReadString(reader, ordActualDelivery),
                    FinalIgmRecDt = ReadString(reader, ordFinalIgm),
                    ShipArrivedDate = ReadString(reader, ordShipArrived),
                    DischargeDate = ReadString(reader, ordDischarge),
                    EstimatedDeliveryDate = ReadString(reader, ordEstDel),
                    Remarks = ReadString(reader, ordRemarks),
                    Term = ReadString(reader, ordTerm),
                    VesselName = ReadString(reader, ordVessel),
                    ContainerNo = ReadString(reader, ordContainerNo),
                    FreightForwarder = ReadString(reader, ordForwarder),
                    CustomerId = ReadString(reader, ordCustomerId),
                    CustomerName = ReadString(reader, ordCustomerName)
                });
            }

            return (items, totalCount);
        }

        public async Task<List<PendingJobItemDto>> GetPendingJobExportDataAsync(PendingJobFilterRequestDto filter, CancellationToken cancellationToken = default)
        {
            filter ??= new PendingJobFilterRequestDto();
            bool isSea = await ResolveIsSeaModeAsync(filter, cancellationToken);
            var items = await LoadFilteredPendingJobsAsync(filter, isSea, cancellationToken);
            for (int i = 0; i < items.Count; i++)
            {
                items[i].Sl = i + 1;
            }
            return items;
        }

        public async Task<PendingJobExportPreviewDto> GetPendingJobPreviewAsync(PendingJobFilterRequestDto filter, string format = "Excel", CancellationToken cancellationToken = default)
        {
            filter ??= new PendingJobFilterRequestDto();
            bool isSea = await ResolveIsSeaModeAsync(filter, cancellationToken);
            var items = await LoadFilteredPendingJobsAsync(filter, isSea, cancellationToken);
            for (int i = 0; i < items.Count; i++)
            {
                items[i].Sl = i + 1;
            }

            var normalizedFormat = string.Equals(format, "PDF", StringComparison.OrdinalIgnoreCase) ? "PDF" : "Excel";
            return new PendingJobExportPreviewDto
            {
                ReportTitle = $"Customer Job Portal - Pending Job Report ({(isSea ? "Sea" : "Air")})",
                Format = normalizedFormat,
                Mode = isSea ? "Sea" : "Air",
                GeneratedAt = DateTime.Now.ToString("dd/MM/yyyy hh:mm tt"),
                TotalRecords = items.Count,
                AppliedFilters = BuildAppliedFilters(filter, isSea),
                PreviewRows = items.Take(200).ToList()
            };
        }

        public Task<PendingJobSummaryDto> GetPendingJobSummaryAsync(string? customerId, string? shipmentTypeId = null, CancellationToken cancellationToken = default)
        {
            return GetPendingJobSummaryAsync(new PendingJobFilterRequestDto
            {
                CustomerId = customerId,
                ShipmentTypeId = shipmentTypeId
            }, cancellationToken);
        }

        public async Task<PendingJobSummaryDto> GetPendingJobSummaryAsync(PendingJobFilterRequestDto filter, CancellationToken cancellationToken = default)
        {
            filter ??= new PendingJobFilterRequestDto();
            var summary = new PendingJobSummaryDto();
            if (string.IsNullOrWhiteSpace(_connectionString))
            {
                return summary;
            }

            string customerId = (filter.CustomerId ?? string.Empty).Trim();
            string shipmentTypeId = (filter.ShipmentTypeId ?? string.Empty).Trim();
            string portTypeId = (filter.PortTypeId ?? string.Empty).Trim();
            var (dateUse, fromDate, toDate) = ParseDates(filter.FromDate, filter.ToDate);

            try
            {
                await using var conn = new SqlConnection(_connectionString);
                await conn.OpenAsync(cancellationToken);

                if (dateUse == "N" && string.IsNullOrEmpty(portTypeId))
                {
                    await using var cmd = new SqlCommand("dbo.prc_JobPortal_JobStatusExceptAll", conn)
                    {
                        CommandType = CommandType.StoredProcedure,
                        CommandTimeout = SqlTimeoutSeconds
                    };
                    cmd.Parameters.Add(new SqlParameter("@CustomerId", SqlDbType.NVarChar, 50) { Value = customerId });
                    cmd.Parameters.Add(new SqlParameter("@ShipmentModeId", SqlDbType.NVarChar, 50) { Value = shipmentTypeId });

                    await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
                    while (reader.FieldCount == 0 && await reader.NextResultAsync(cancellationToken)) { }

                    if (reader.FieldCount > 0 && await reader.ReadAsync(cancellationToken))
                    {
                        summary.TotalJobs = GetInt(reader, "TotalJob");
                        summary.PendingJobs = GetInt(reader, "TotalPending");
                        summary.InTransitJobs = GetInt(reader, "totalInTransit");
                        summary.DeliveredJobs = GetInt(reader, "TotalDelivered");
                    }
                }
                else
                {
                    // Filtered summary matching dbo.prc_JobPortal_JobStatusExceptAll status rules
                    const string sql = @"
SELECT
    COUNT(d.JobNo) AS TotalJob,
    SUM(CASE WHEN ISNULL(d.ShipmentStatus, '') = '' THEN 1 ELSE 0 END) AS TotalPending,
    SUM(CASE WHEN ISNULL(d.ShipmentStatus, '') IN ('01', '02', '03', '04', '05') THEN 1 ELSE 0 END) AS totalInTransit,
    SUM(CASE WHEN ISNULL(d.ShipmentStatus, '') = '06' THEN 1 ELSE 0 END) AS TotalDelivered
FROM Sep_Documentation d WITH (NOLOCK)
LEFT OUTER JOIN Sales_Def_PortName p WITH (NOLOCK) ON d.PortNameId = p.PortNameId
WHERE (ISNULL(@CustomerId, '') = '' OR d.CustomerID = @CustomerId)
  AND (@DateUse = 'N' OR (@DateUse = 'Y' AND d.Date BETWEEN @FromDate AND @ToDate))
  AND (ISNULL(@PortTypeId, '') = '' OR p.PortId IN (SELECT Item FROM dbo.SplitString(@PortTypeId, ',')))
  AND (ISNULL(@ShipmentTypeId, '') = '' OR d.ExpenseTypeID IN (SELECT Item FROM dbo.SplitString(@ShipmentTypeId, ',')));";

                    await using var cmd = new SqlCommand(sql, conn)
                    {
                        CommandType = CommandType.Text,
                        CommandTimeout = SqlTimeoutSeconds
                    };
                    cmd.Parameters.Add(new SqlParameter("@CustomerId", SqlDbType.NVarChar, 50) { Value = customerId });
                    cmd.Parameters.Add(new SqlParameter("@DateUse", SqlDbType.NVarChar, 10) { Value = dateUse });
                    cmd.Parameters.Add(new SqlParameter("@FromDate", SqlDbType.DateTime) { Value = (object?)fromDate ?? DBNull.Value });
                    cmd.Parameters.Add(new SqlParameter("@ToDate", SqlDbType.DateTime) { Value = (object?)toDate ?? DBNull.Value });
                    cmd.Parameters.Add(new SqlParameter("@PortTypeId", SqlDbType.NVarChar, -1) { Value = portTypeId });
                    cmd.Parameters.Add(new SqlParameter("@ShipmentTypeId", SqlDbType.NVarChar, -1) { Value = shipmentTypeId });

                    await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
                    if (await reader.ReadAsync(cancellationToken))
                    {
                        summary.TotalJobs = GetInt(reader, "TotalJob");
                        summary.PendingJobs = GetInt(reader, "TotalPending");
                        summary.InTransitJobs = GetInt(reader, "totalInTransit");
                        summary.DeliveredJobs = GetInt(reader, "TotalDelivered");
                    }
                }
            }
            catch (Exception ex)
            {
                _logger.LogError(ex, "Error loading job summary for CustomerId={CustomerId}", customerId);
            }

            return summary;
        }

        public async Task<byte[]> GeneratePendingJobsExcelAsync(PendingJobFilterRequestDto filter, CancellationToken cancellationToken = default)
        {
            filter ??= new PendingJobFilterRequestDto();
            bool isSea = await ResolveIsSeaModeAsync(filter, cancellationToken);
            var rows = await LoadFilteredPendingJobsAsync(filter, isSea, cancellationToken);
            for (int i = 0; i < rows.Count; i++) rows[i].Sl = i + 1;

            var appliedFilters = BuildAppliedFilters(filter, isSea);

            // Exact columns matching JobStatus (2).xls (Air - 21 cols) and JobStatus (5).xls (Sea - 26 cols)
            var headers = isSea
                ? new[]
                {
                    "SL. No.", "Job No", "Job Date", "Shipment Mode", "Port", "Doc's Rec. Dt.",
                    "Invoice No", "Invoice Value", "Container /Pkgs", "Shipper", "B/L No",
                    "ETD Date", "Final IGM Rec.Date", "Ship Arrived", "Unstaff/Discharge",
                    "Docs. Bank Sign", "B/E No.", "B/E Date", "Est. Delivery Dt.",
                    "Actual Delivery Dt.", "Shipment Status", "Remarks", "Term",
                    "Vessel Name & R-No", "Container No.", "Forwarder Name & Phone No."
                }
                : new[]
                {
                    "SL. No.", "Job No", "Job Date", "Shipment Mode", "Port", "Doc's Rec. Dt.",
                    "Invoice No", "Invoice Value", "Material Name & Pkgs Qty", "Express Name, Country",
                    "L/C No.", "Express/HAWB No.", "MAWB No.", "ETD Date", "Flight Actual Arrival Dt.",
                    "Arival Notice Rcvd From Express Dt.", "Bill of Entry No", "Bill of Entry Date",
                    "Actual Delivery Dt.", "Shipment Status", "Remarks"
                };

            int colCount = headers.Length;

            using var workbook = new XLWorkbook();
            var ws = workbook.Worksheets.Add(isSea ? "Pending Jobs (Sea)" : "Pending Jobs (Air)");

            // Company Header Block
            ws.Cell(1, 1).Value = CompanyName;
            ws.Cell(1, 1).Style.Font.Bold = true;
            ws.Cell(1, 1).Style.Font.FontSize = 14;
            ws.Cell(1, 1).Style.Font.FontColor = XLColor.FromHtml("#003366");
            ws.Range(1, 1, 1, colCount).Merge();

            ws.Cell(2, 1).Value = $"{HeaderAddress}   |   {HeaderTel}   |   {HeaderEmail}";
            ws.Cell(2, 1).Style.Font.FontSize = 9;
            ws.Cell(2, 1).Style.Font.FontColor = XLColor.FromHtml("#334155");
            ws.Range(2, 1, 2, colCount).Merge();

            ws.Cell(3, 1).Value = $"Customer Job Portal - Pending Job Report ({(isSea ? "Sea Freight" : "Air Freight")})";
            ws.Cell(3, 1).Style.Font.Bold = true;
            ws.Cell(3, 1).Style.Font.FontSize = 11;
            ws.Range(3, 1, 3, colCount).Merge();

            string filterSummary = string.Join(" | ", appliedFilters.Select(f => $"{f.Label}: {f.Value}"));
            ws.Cell(4, 1).Value = $"Generated: {DateTime.Now:dd/MM/yyyy hh:mm tt}   |   Total Records: {rows.Count}" +
                (string.IsNullOrWhiteSpace(filterSummary) ? string.Empty : $"   |   {filterSummary}");
            ws.Cell(4, 1).Style.Font.FontSize = 9;
            ws.Cell(4, 1).Style.Font.FontColor = XLColor.FromHtml("#475569");
            ws.Range(4, 1, 4, colCount).Merge();

            const int headerRow = 6;
            for (int c = 0; c < colCount; c++)
            {
                var cell = ws.Cell(headerRow, c + 1);
                cell.Value = headers[c];
                cell.Style.Font.Bold = true;
                cell.Style.Font.FontColor = XLColor.White;
                cell.Style.Fill.BackgroundColor = XLColor.FromHtml("#003366");
                cell.Style.Alignment.Horizontal = XLAlignmentHorizontalValues.Center;
                cell.Style.Alignment.Vertical = XLAlignmentVerticalValues.Center;
                cell.Style.Alignment.WrapText = true;
                cell.Style.Border.OutsideBorder = XLBorderStyleValues.Thin;
            }
            ws.Row(headerRow).Height = 28;

            int currentRow = headerRow + 1;
            foreach (var r in rows)
            {
                if (isSea)
                {
                    ws.Cell(currentRow, 1).Value = r.Sl;
                    ws.Cell(currentRow, 2).Value = r.JobNo;
                    ws.Cell(currentRow, 3).Value = r.JobDate;
                    ws.Cell(currentRow, 4).Value = r.ExpenseType;
                    ws.Cell(currentRow, 5).Value = r.PortName;
                    ws.Cell(currentRow, 6).Value = r.DocReceivedDate;
                    ws.Cell(currentRow, 7).Value = r.InvoiceNo;
                    SetInvoiceValueCell(ws.Cell(currentRow, 8), r.InvoiceValue);
                    ws.Cell(currentRow, 9).Value = r.ContainerPkgs;
                    ws.Cell(currentRow, 10).Value = r.Shipper;
                    ws.Cell(currentRow, 11).Value = r.BillNo;
                    ws.Cell(currentRow, 12).Value = r.EtdDate;
                    ws.Cell(currentRow, 13).Value = r.FinalIgmRecDt;
                    ws.Cell(currentRow, 14).Value = r.ShipArrivedDate;
                    ws.Cell(currentRow, 15).Value = r.DischargeDate;
                    ws.Cell(currentRow, 16).Value = r.DocsBankSignDate;
                    ws.Cell(currentRow, 17).Value = r.BeNo;
                    ws.Cell(currentRow, 18).Value = r.BeDate;
                    ws.Cell(currentRow, 19).Value = r.EstimatedDeliveryDate;
                    ws.Cell(currentRow, 20).Value = r.ActualDeliveryDate;
                    ws.Cell(currentRow, 21).Value = r.ShipmentStatus;
                    ws.Cell(currentRow, 22).Value = r.Remarks;
                    ws.Cell(currentRow, 23).Value = r.Term;
                    ws.Cell(currentRow, 24).Value = r.VesselName;
                    ws.Cell(currentRow, 25).Value = r.ContainerNo;
                    ws.Cell(currentRow, 26).Value = r.FreightForwarder;
                    ws.Cell(currentRow, 21).Style.Alignment.Horizontal = XLAlignmentHorizontalValues.Center;
                }
                else
                {
                    ws.Cell(currentRow, 1).Value = r.Sl;
                    ws.Cell(currentRow, 2).Value = r.JobNo;
                    ws.Cell(currentRow, 3).Value = r.JobDate;
                    ws.Cell(currentRow, 4).Value = r.ExpenseType;
                    ws.Cell(currentRow, 5).Value = r.PortName;
                    ws.Cell(currentRow, 6).Value = r.DocReceivedDate;
                    ws.Cell(currentRow, 7).Value = r.InvoiceNo;
                    SetInvoiceValueCell(ws.Cell(currentRow, 8), r.InvoiceValue);
                    ws.Cell(currentRow, 9).Value = r.MaterialNamePkgsQty;
                    ws.Cell(currentRow, 10).Value = r.ExpressNameCountry;
                    ws.Cell(currentRow, 11).Value = r.LcNo;
                    ws.Cell(currentRow, 12).Value = r.HawbNo;
                    ws.Cell(currentRow, 13).Value = r.MawbNo;
                    ws.Cell(currentRow, 14).Value = r.EtdDate;
                    ws.Cell(currentRow, 15).Value = r.FlightActualDeliveryDate;
                    ws.Cell(currentRow, 16).Value = r.ArrivalNoticeRcvdExpressDate;
                    ws.Cell(currentRow, 17).Value = r.BeNo;
                    ws.Cell(currentRow, 18).Value = r.BeDate;
                    ws.Cell(currentRow, 19).Value = r.ActualDeliveryDate;
                    ws.Cell(currentRow, 20).Value = r.ShipmentStatus;
                    ws.Cell(currentRow, 21).Value = r.Remarks;
                    ws.Cell(currentRow, 20).Style.Alignment.Horizontal = XLAlignmentHorizontalValues.Center;
                }

                for (int c = 1; c <= colCount; c++)
                {
                    ws.Cell(currentRow, c).Style.Border.OutsideBorder = XLBorderStyleValues.Thin;
                    ws.Cell(currentRow, c).Style.Border.OutsideBorderColor = XLColor.FromHtml("#CBD5E1");
                    ws.Cell(currentRow, c).Style.Font.FontSize = 9;
                }
                ws.Cell(currentRow, 1).Style.Alignment.Horizontal = XLAlignmentHorizontalValues.Center;
                ws.Cell(currentRow, 8).Style.Alignment.Horizontal = XLAlignmentHorizontalValues.Right;

                currentRow++;
            }

            // Company Footer Block
            int footerStart = currentRow + 1;
            ws.Cell(footerStart, 1).Value = FooterHeadOffice;
            ws.Cell(footerStart + 1, 1).Value = FooterLogisticsHub;
            ws.Cell(footerStart + 2, 1).Value = FooterChittagongOffice;
            for (int r = footerStart; r <= footerStart + 2; r++)
            {
                ws.Cell(r, 1).Style.Font.FontSize = 8.5;
                ws.Cell(r, 1).Style.Font.FontColor = XLColor.FromHtml("#475569");
                ws.Range(r, 1, r, colCount).Merge();
            }

            ws.SheetView.FreezeRows(headerRow);
            ws.Columns().AdjustToContents(8, 42);

            using var stream = new MemoryStream();
            workbook.SaveAs(stream);
            return stream.ToArray();
        }

        public async Task<byte[]> GeneratePendingJobsPdfAsync(PendingJobFilterRequestDto filter, CancellationToken cancellationToken = default)
        {
            filter ??= new PendingJobFilterRequestDto();
            bool isSea = await ResolveIsSeaModeAsync(filter, cancellationToken);
            var rows = await LoadFilteredPendingJobsAsync(filter, isSea, cancellationToken);
            for (int i = 0; i < rows.Count; i++) rows[i].Sl = i + 1;

            var appliedFilters = BuildAppliedFilters(filter, isSea);
            string filterLine = string.Join(" | ", appliedFilters.Select(f => $"{f.Label}: {f.Value}"));
            string generatedAt = DateTime.Now.ToString("dd/MM/yyyy hh:mm tt");

            byte[]? logoBytes = TryLoadLogoBytes();

            var pdfHeaders = isSea
                ? new[]
                {
                    "SL", "Job No", "Job Dt", "Mode", "Port", "Doc Rec.",
                    "Inv. No", "Inv. Val", "Cont./Pkgs", "Shipper", "B/L No",
                    "ETD", "IGM Rec.", "Ship Arr.", "Discharge", "Bank Sign",
                    "B/E No", "B/E Dt", "Est. Del.", "Act. Del.", "Status",
                    "Remarks", "Term", "Vessel", "Cont. No", "Forwarder"
                }
                : new[]
                {
                    "SL", "Job No", "Job Dt", "Mode", "Port", "Doc Rec.",
                    "Inv. No", "Inv. Val", "Material & Qty", "Express/Ctry",
                    "L/C No", "HAWB No", "MAWB No", "ETD", "Flight Arr.",
                    "Arr. Notice", "B/E No", "B/E Dt", "Delivery Dt", "Status", "Remarks"
                };

            var document = Document.Create(container =>
            {
                container.Page(page =>
                {
                    page.Size(PageSizes.A4.Landscape());
                    page.Margin(12);
                    page.DefaultTextStyle(x => x.FontSize(6f).FontColor("#1E293B"));

                    page.Header().Column(col =>
                    {
                        col.Item().Row(row =>
                        {
                            if (logoBytes != null)
                            {
                                row.ConstantItem(46).Height(32).Image(logoBytes).FitArea();
                            }
                            row.RelativeItem().Column(titleCol =>
                            {
                                titleCol.Item().Text(CompanyName).Bold().FontSize(12).FontColor("#003366");
                                titleCol.Item().Text($"{HeaderAddress}  |  {HeaderTel}  |  {HeaderEmail}").FontSize(6.8f).FontColor("#334155");
                                titleCol.Item().Text($"Customer Job Portal - Pending Job Report ({(isSea ? "Sea Freight" : "Air Freight")})").Bold().FontSize(9).FontColor("#0F172A");
                                titleCol.Item().Text($"Generated: {generatedAt}   |   Total Records: {rows.Count}").FontSize(6.8f).FontColor("#475569");
                            });
                        });

                        if (!string.IsNullOrWhiteSpace(filterLine))
                        {
                            col.Item().PaddingTop(2).Text(filterLine).FontSize(6.5f).FontColor("#334155");
                        }

                        col.Item().PaddingVertical(3).LineHorizontal(1).LineColor("#CBD5E1");
                    });

                    page.Content().Table(table =>
                    {
                        table.ColumnsDefinition(columns =>
                        {
                            columns.ConstantColumn(18); // SL
                            for (int c = 1; c < pdfHeaders.Length; c++)
                            {
                                columns.RelativeColumn(1f);
                            }
                        });

                        table.Header(header =>
                        {
                            foreach (var h in pdfHeaders)
                            {
                                header.Cell()
                                    .Background("#003366")
                                    .Border(0.5f)
                                    .BorderColor("#1E3A5F")
                                    .Padding(2.5f)
                                    .AlignCenter()
                                    .AlignMiddle()
                                    .Text(h).Bold().FontSize(5.5f).FontColor("#FFFFFF");
                            }
                        });

                        if (rows.Count == 0)
                        {
                            table.Cell().ColumnSpan((uint)pdfHeaders.Length).Padding(12).AlignCenter()
                                .Text("No pending job records found for the selected criteria.").Italic().FontColor("#64748B");
                        }
                        else
                        {
                            for (int i = 0; i < rows.Count; i++)
                            {
                                var r = rows[i];
                                string bg = i % 2 == 1 ? "#F8FAFC" : "#FFFFFF";
                                string invVal = r.InvoiceValue.HasValue ? $"{r.CurrencySymbol} {r.InvoiceValue.Value:N2}" : string.Empty;

                                AddPdfCell(table, r.Sl.ToString(), bg, alignCenter: true);
                                AddPdfCell(table, r.JobNo, bg, bold: true);
                                AddPdfCell(table, r.JobDate, bg);
                                AddPdfCell(table, r.ExpenseType, bg);
                                AddPdfCell(table, r.PortName, bg);
                                AddPdfCell(table, r.DocReceivedDate, bg);
                                AddPdfCell(table, r.InvoiceNo, bg);
                                AddPdfCell(table, invVal, bg, alignRight: true);

                                if (isSea)
                                {
                                    AddPdfCell(table, r.ContainerPkgs, bg);
                                    AddPdfCell(table, r.Shipper, bg);
                                    AddPdfCell(table, r.BillNo, bg);
                                    AddPdfCell(table, r.EtdDate, bg);
                                    AddPdfCell(table, r.FinalIgmRecDt, bg);
                                    AddPdfCell(table, r.ShipArrivedDate, bg);
                                    AddPdfCell(table, r.DischargeDate, bg);
                                    AddPdfCell(table, r.DocsBankSignDate, bg);
                                    AddPdfCell(table, r.BeNo, bg);
                                    AddPdfCell(table, r.BeDate, bg);
                                    AddPdfCell(table, r.EstimatedDeliveryDate, bg);
                                    AddPdfCell(table, r.ActualDeliveryDate, bg);
                                    AddPdfCell(table, r.ShipmentStatus, bg, alignCenter: true);
                                    AddPdfCell(table, r.Remarks, bg);
                                    AddPdfCell(table, r.Term, bg);
                                    AddPdfCell(table, r.VesselName, bg);
                                    AddPdfCell(table, r.ContainerNo, bg);
                                    AddPdfCell(table, r.FreightForwarder, bg);
                                }
                                else
                                {
                                    AddPdfCell(table, r.MaterialNamePkgsQty, bg);
                                    AddPdfCell(table, r.ExpressNameCountry, bg);
                                    AddPdfCell(table, r.LcNo, bg);
                                    AddPdfCell(table, r.HawbNo, bg);
                                    AddPdfCell(table, r.MawbNo, bg);
                                    AddPdfCell(table, r.EtdDate, bg);
                                    AddPdfCell(table, r.FlightActualDeliveryDate, bg);
                                    AddPdfCell(table, r.ArrivalNoticeRcvdExpressDate, bg);
                                    AddPdfCell(table, r.BeNo, bg);
                                    AddPdfCell(table, r.BeDate, bg);
                                    AddPdfCell(table, r.ActualDeliveryDate, bg);
                                    AddPdfCell(table, r.ShipmentStatus, bg, alignCenter: true);
                                    AddPdfCell(table, r.Remarks, bg);
                                }
                            }
                        }
                    });

                    page.Footer().Column(fcol =>
                    {
                        fcol.Item().PaddingTop(3).LineHorizontal(0.5f).LineColor("#CBD5E1");
                        fcol.Item().PaddingTop(2).Text(FooterHeadOffice).FontSize(5.8f).FontColor("#475569");
                        fcol.Item().Text($"{FooterLogisticsHub}  |  {FooterChittagongOffice}").FontSize(5.8f).FontColor("#475569");
                        fcol.Item().PaddingTop(2).Row(row =>
                        {
                            row.RelativeItem().Text($"Printed: {generatedAt}").FontSize(6f).FontColor("#64748B");
                            row.RelativeItem().AlignRight().Text(x =>
                            {
                                x.Span("Page ").FontSize(6f).FontColor("#64748B");
                                x.CurrentPageNumber().FontSize(6f).FontColor("#64748B");
                                x.Span(" of ").FontSize(6f).FontColor("#64748B");
                                x.TotalPages().FontSize(6f).FontColor("#64748B");
                            });
                        });
                    });
                });
            });

            return document.GeneratePdf();
        }

        public async Task<List<CommonSelectModel>> GetPortTypesAsync(CancellationToken cancellationToken = default)
        {
            var list = await _portTypeService.SelectionPortTypeAsync();
            return list?
                .Where(x => !string.IsNullOrWhiteSpace(x.Code) && !string.IsNullOrWhiteSpace(x.Name))
                .OrderBy(x => x.Name)
                .ToList() ?? new List<CommonSelectModel>();
        }

        public async Task<List<CommonSelectModel>> GetShipmentTypesAsync(CancellationToken cancellationToken = default)
        {
            var list = await _shipmentMode.GetAllExpenseTypesAsync();
            return list?
                .Where(x => !string.IsNullOrWhiteSpace(x.ExpenseTypeID) && !string.IsNullOrWhiteSpace(x.ExpenseType))
                .Select(x => new CommonSelectModel
                {
                    Code = x.ExpenseTypeID,
                    Name = x.ExpenseType
                })
                .OrderBy(x => x.Name)
                .ToList() ?? new List<CommonSelectModel>();
        }

        public async Task<List<CommonSelectModel>> GetJobPrefixesAsync(CancellationToken cancellationToken = default)
        {
            return await _dbContext.SalesDefPrefixes
                .AsNoTracking()
                .Where(p => !string.IsNullOrWhiteSpace(p.PrifixName))
                .OrderBy(p => p.PrifixName)
                .Select(p => new CommonSelectModel
                {
                    Code = p.PrifixName,
                    Name = string.IsNullOrWhiteSpace(p.ShortName) ? p.PrifixName : $"{p.PrifixName} ({p.ShortName})"
                })
                .ToListAsync(cancellationToken);
        }

        public async Task<List<CommonSelectModel>> GetCustomersAsync(CancellationToken cancellationToken = default)
        {
            var list = await _customerService.SelectionCustomerAsync();
            return list?
                .Where(x => !string.IsNullOrWhiteSpace(x.Code) && !string.IsNullOrWhiteSpace(x.Name))
                .OrderBy(x => x.Name)
                .ToList() ?? new List<CommonSelectModel>();
        }

        private async Task<bool> ResolveIsSeaModeAsync(PendingJobFilterRequestDto filter, CancellationToken cancellationToken)
        {
            if (string.Equals(filter.Mode, "Sea", StringComparison.OrdinalIgnoreCase)) return true;
            if (string.Equals(filter.Mode, "Air", StringComparison.OrdinalIgnoreCase)) return false;

            var shipTypeId = (filter.ShipmentTypeId ?? string.Empty).Trim();
            if (!string.IsNullOrEmpty(shipTypeId))
            {
                var modes = await _shipmentMode.GetAllExpenseTypesAsync();
                var match = modes?.FirstOrDefault(m => string.Equals(m.ExpenseTypeID?.Trim(), shipTypeId, StringComparison.OrdinalIgnoreCase));
                if (match != null)
                {
                    if (string.Equals(match.transportModeTypeId?.Trim(), "002", StringComparison.OrdinalIgnoreCase))
                        return true;
                    if ((match.ExpenseType ?? string.Empty).Contains("Sea", StringComparison.OrdinalIgnoreCase))
                        return true;
                }
            }

            return false;
        }

        private async Task<List<PendingJobItemDto>> LoadFilteredPendingJobsAsync(PendingJobFilterRequestDto filter, bool isSea, CancellationToken cancellationToken)
        {
            if (string.IsNullOrWhiteSpace(_connectionString))
            {
                return new List<PendingJobItemDto>();
            }

            var statusFilter = (filter.ShipmentStatus ?? "Pending").Trim();
            string statusLower = statusFilter.ToLowerInvariant();
            var (dateUse, fromDate, toDate) = ParseDates(filter.FromDate, filter.ToDate);
            string customerId = (filter.CustomerId ?? string.Empty).Trim();
            string portTypeId = (filter.PortTypeId ?? string.Empty).Trim();
            string shipmentTypeId = (filter.ShipmentTypeId ?? string.Empty).Trim();

            var procTargets = new List<(string ProcName, string DefaultStatus)>();
            if (statusLower == "pending" || statusLower.Contains("pend"))
            {
                procTargets.Add((isSea ? "dbo.Proc_CustomerJobStatusPendingReportForSea" : "dbo.Proc_CustomerJobStatusPendingExceptAll", "Pending"));
            }
            else if (statusLower == "in transit" || statusLower == "transit")
            {
                procTargets.Add((isSea ? "dbo.Proc_CustomerJobStatusInTransitSea" : "dbo.Proc_CustomerJobStatusInTransitExceptAll", "In Transit"));
            }
            else if (statusLower == "delivered" || statusLower.Contains("deliver"))
            {
                procTargets.Add((isSea ? "dbo.Proc_CustomerJobStatusDeliveredSea" : "dbo.Proc_CustomerJobStatusDeliveryExceptAll", "Delivered"));
            }
            else
            {
                procTargets.Add((isSea ? "dbo.Proc_CustomerJobStatusPendingReportForSea" : "dbo.Proc_CustomerJobStatusPendingExceptAll", "Pending"));
                procTargets.Add((isSea ? "dbo.Proc_CustomerJobStatusInTransitSea" : "dbo.Proc_CustomerJobStatusInTransitExceptAll", "In Transit"));
                procTargets.Add((isSea ? "dbo.Proc_CustomerJobStatusDeliveredSea" : "dbo.Proc_CustomerJobStatusDeliveryExceptAll", "Delivered"));
            }

            async Task<List<PendingJobItemDto>> LoadProcAsync(string procName, string defaultStatus)
            {
                string cacheKey = $"CJP_Jobs|{procName}|{dateUse}|{fromDate:yyyyMMdd}|{toDate:yyyyMMdd}|{customerId}|{portTypeId}|{shipmentTypeId}";
                if (_cache != null)
                {
                    return await _cache.GetOrCreateAsync(cacheKey, async entry =>
                    {
                        entry.AbsoluteExpirationRelativeToNow = SpCacheDuration;
                        return await ExecutePendingSpAsync(procName, defaultStatus, dateUse, fromDate, toDate, customerId, portTypeId, shipmentTypeId, cancellationToken);
                    }) ?? new List<PendingJobItemDto>();
                }
                return await ExecutePendingSpAsync(procName, defaultStatus, dateUse, fromDate, toDate, customerId, portTypeId, shipmentTypeId, cancellationToken);
            }

            List<PendingJobItemDto> rawRows;
            if (procTargets.Count == 1)
            {
                rawRows = await LoadProcAsync(procTargets[0].ProcName, procTargets[0].DefaultStatus);
            }
            else
            {
                var tasks = procTargets.Select(t => LoadProcAsync(t.ProcName, t.DefaultStatus)).ToList();
                await Task.WhenAll(tasks);
                rawRows = tasks.SelectMany(t => t.Result).OrderBy(x => x.JobNo).ToList();
            }

            IEnumerable<PendingJobItemDto> query = rawRows;

            if (!string.IsNullOrWhiteSpace(filter.JobNoPrefix))
            {
                var prefix = filter.JobNoPrefix.Trim();
                query = query.Where(x => x.JobNo.StartsWith(prefix, StringComparison.OrdinalIgnoreCase)
                                      || x.JobNo.Contains(prefix, StringComparison.OrdinalIgnoreCase));
            }

            if (!string.IsNullOrWhiteSpace(filter.SearchTerm))
            {
                var term = filter.SearchTerm.Trim();
                query = query.Where(x =>
                    x.JobNo.Contains(term, StringComparison.OrdinalIgnoreCase) ||
                    x.InvoiceNo.Contains(term, StringComparison.OrdinalIgnoreCase) ||
                    x.LcNo.Contains(term, StringComparison.OrdinalIgnoreCase) ||
                    x.HawbNo.Contains(term, StringComparison.OrdinalIgnoreCase) ||
                    x.MawbNo.Contains(term, StringComparison.OrdinalIgnoreCase) ||
                    x.BillNo.Contains(term, StringComparison.OrdinalIgnoreCase) ||
                    x.BeNo.Contains(term, StringComparison.OrdinalIgnoreCase) ||
                    x.PortName.Contains(term, StringComparison.OrdinalIgnoreCase) ||
                    x.ExpenseType.Contains(term, StringComparison.OrdinalIgnoreCase) ||
                    x.MaterialNamePkgsQty.Contains(term, StringComparison.OrdinalIgnoreCase) ||
                    x.ContainerPkgs.Contains(term, StringComparison.OrdinalIgnoreCase) ||
                    x.VesselName.Contains(term, StringComparison.OrdinalIgnoreCase) ||
                    x.ContainerNo.Contains(term, StringComparison.OrdinalIgnoreCase) ||
                    x.CustomerName.Contains(term, StringComparison.OrdinalIgnoreCase) ||
                    x.Remarks.Contains(term, StringComparison.OrdinalIgnoreCase));
            }

            return query.ToList();
        }

        private async Task<List<PendingJobItemDto>> ExecutePendingSpAsync(
            string procName,
            string defaultStatus,
            string dateUse,
            DateTime? fromDate,
            DateTime? toDate,
            string customerId,
            string portTypeId,
            string shipmentTypeId,
            CancellationToken cancellationToken)
        {
            var rawRows = new List<PendingJobItemDto>();
            await using var conn = new SqlConnection(_connectionString);
            await conn.OpenAsync(cancellationToken);

            await using var cmd = new SqlCommand(procName, conn)
            {
                CommandType = CommandType.StoredProcedure,
                CommandTimeout = SqlTimeoutSeconds
            };

            cmd.Parameters.Add(new SqlParameter("@DateUse", SqlDbType.NVarChar, 50) { Value = dateUse });
            cmd.Parameters.Add(new SqlParameter("@FromDate", SqlDbType.DateTime) { Value = (object?)fromDate ?? DBNull.Value });
            cmd.Parameters.Add(new SqlParameter("@ToDate", SqlDbType.DateTime) { Value = (object?)toDate ?? DBNull.Value });
            cmd.Parameters.Add(new SqlParameter("@CustomerId", SqlDbType.NVarChar, -1) { Value = customerId });
            cmd.Parameters.Add(new SqlParameter("@PortTypeId", SqlDbType.NVarChar, -1) { Value = portTypeId });
            cmd.Parameters.Add(new SqlParameter("@ShipmentTypeId", SqlDbType.NVarChar, -1) { Value = shipmentTypeId });

            await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
            while (reader.FieldCount == 0 && await reader.NextResultAsync(cancellationToken)) { }

            if (reader.FieldCount == 0)
            {
                return rawRows;
            }

            // Common ordinals
            int ordSl = GetOrdinal(reader, "sl");
            int ordJobNo = GetOrdinal(reader, "JobNo");
            int ordJobDate = GetOrdinal(reader, "JobDate");
            int ordExpenseType = GetOrdinal(reader, "ExpenseType");
            int ordPortName = GetOrdinal(reader, "PortName");
            int ordDocReceivedDate = GetOrdinal(reader, "DocReceivedDate");
            int ordInvoiceNo = GetOrdinal(reader, "InvoiceNo");
            int ordInvoiceValue = GetOrdinal(reader, "InvoiceValue");
            int ordCurrencySymbol = GetOrdinal(reader, "CurrencySymbol");
            int ordCurrencyName = GetOrdinal(reader, "CurrencyName");
            int ordCurrencyId = GetOrdinal(reader, "CurrencyId");
            int ordStatus = GetOrdinal(reader, "ShipmentStatus");
            int ordEtdDate = GetOrdinal(reader, "EtdDate");
            int ordDocsBankSign = GetOrdinal(reader, "DocsBankSignDate");
            int ordBeNo = GetOrdinal(reader, "BeNo");
            int ordBeDate = GetOrdinal(reader, "BeDate");
            int ordActualDelivery = GetOrdinal(reader, "ActualDeliveryDate");
            int ordRemarks = GetOrdinal(reader, "Remarks");
            int ordCustomerId = GetOrdinal(reader, "CustomerID");
            int ordCustomerName = GetOrdinal(reader, "CustomerName");

            // Air-specific ordinals
            int ordMaterial = GetOrdinal(reader, "MaterialNamePkgsQty");
            int ordExpress = GetOrdinal(reader, "ExpressNameCountry");
            int ordLcNo = GetOrdinal(reader, "LcNo");
            int ordHawbNo = GetOrdinal(reader, "HawbNo");
            int ordMawbNo = GetOrdinal(reader, "MawbNo");
            int ordFlightArr = GetOrdinal(reader, "FlightActualDeliveryDate");
            int ordArrNotice = GetOrdinal(reader, "ArrivalNoticeRcvdExpressDate");

            // Sea-specific ordinals
            int ordContainerPkgs = GetOrdinal(reader, "ContainerPkgs");
            int ordShipper = GetOrdinal(reader, "Shipper");
            int ordBillNo = GetOrdinal(reader, "BillNo");
            int ordFinalIgm = GetOrdinal(reader, "FinalIgmRecDt");
            int ordShipArrived = GetOrdinal(reader, "ShipArrivedDate");
            int ordDischarge = GetOrdinal(reader, "DischargeDate");
            int ordEstDel = GetOrdinal(reader, "EstimatedDeliveryDate");
            int ordTerm = GetOrdinal(reader, "Term");
            int ordVessel = GetOrdinal(reader, "VesselName");
            int ordContainerNo = GetOrdinal(reader, "ContainerNo");
            int ordForwarder = GetOrdinal(reader, "FreightForwarder");

            while (await reader.ReadAsync(cancellationToken))
            {
                var status = ReadString(reader, ordStatus);
                var sym = ReadString(reader, ordCurrencySymbol);
                var cname = ReadString(reader, ordCurrencyName);

                rawRows.Add(new PendingJobItemDto
                {
                    Sl = GetLong(reader, ordSl),
                    JobNo = ReadString(reader, ordJobNo),
                    JobDate = ReadString(reader, ordJobDate),
                    ExpenseType = ReadString(reader, ordExpenseType),
                    PortName = ReadString(reader, ordPortName),
                    DocReceivedDate = ReadString(reader, ordDocReceivedDate),
                    InvoiceNo = ReadString(reader, ordInvoiceNo),
                    InvoiceValue = ReadDecimal(reader, ordInvoiceValue),
                    CurrencySymbol = string.IsNullOrWhiteSpace(sym) ? "$" : sym,
                    CurrencyName = string.IsNullOrWhiteSpace(cname) ? "USD" : cname,
                    CurrencyId = ReadString(reader, ordCurrencyId),
                    ShipmentStatus = string.IsNullOrWhiteSpace(status) ? defaultStatus : status,
                    EtdDate = ReadString(reader, ordEtdDate),
                    DocsBankSignDate = ReadString(reader, ordDocsBankSign),
                    BeNo = ReadString(reader, ordBeNo),
                    BeDate = ReadString(reader, ordBeDate),
                    ActualDeliveryDate = ReadString(reader, ordActualDelivery),
                    Remarks = ReadString(reader, ordRemarks),
                    CustomerId = ReadString(reader, ordCustomerId),
                    CustomerName = ReadString(reader, ordCustomerName),

                    // Air
                    MaterialNamePkgsQty = ReadString(reader, ordMaterial),
                    ExpressNameCountry = ReadString(reader, ordExpress),
                    LcNo = ReadString(reader, ordLcNo),
                    HawbNo = ReadString(reader, ordHawbNo),
                    MawbNo = ReadString(reader, ordMawbNo),
                    FlightActualDeliveryDate = ReadString(reader, ordFlightArr),
                    ArrivalNoticeRcvdExpressDate = ReadString(reader, ordArrNotice),

                    // Sea
                    ContainerPkgs = ReadString(reader, ordContainerPkgs),
                    Shipper = ReadString(reader, ordShipper),
                    BillNo = ReadString(reader, ordBillNo),
                    FinalIgmRecDt = ReadString(reader, ordFinalIgm),
                    ShipArrivedDate = ReadString(reader, ordShipArrived),
                    DischargeDate = ReadString(reader, ordDischarge),
                    EstimatedDeliveryDate = ReadString(reader, ordEstDel),
                    Term = ReadString(reader, ordTerm),
                    VesselName = ReadString(reader, ordVessel),
                    ContainerNo = ReadString(reader, ordContainerNo),
                    FreightForwarder = ReadString(reader, ordForwarder)
                });
            }

            return rawRows;
        }

        private static List<PendingJobExportFilterItemDto> BuildAppliedFilters(PendingJobFilterRequestDto filter, bool isSea)
        {
            var list = new List<PendingJobExportFilterItemDto>
            {
                new() { Label = "Mode", Value = isSea ? "Sea Freight" : "Air Freight" }
            };
            if (!string.IsNullOrWhiteSpace(filter.FromDate) && !string.IsNullOrWhiteSpace(filter.ToDate))
                list.Add(new PendingJobExportFilterItemDto { Label = "Date Range", Value = $"{filter.FromDate} to {filter.ToDate}" });
            if (!string.IsNullOrWhiteSpace(filter.CustomerId))
                list.Add(new PendingJobExportFilterItemDto { Label = "Customer", Value = filter.CustomerId.Trim() });
            if (!string.IsNullOrWhiteSpace(filter.JobNoPrefix))
                list.Add(new PendingJobExportFilterItemDto { Label = "Job Prefix", Value = filter.JobNoPrefix.Trim() });
            if (!string.IsNullOrWhiteSpace(filter.PortTypeId))
                list.Add(new PendingJobExportFilterItemDto { Label = "Port Type", Value = filter.PortTypeId.Trim() });
            if (!string.IsNullOrWhiteSpace(filter.ShipmentTypeId))
                list.Add(new PendingJobExportFilterItemDto { Label = "Shipment Type", Value = filter.ShipmentTypeId.Trim() });

            list.Add(new PendingJobExportFilterItemDto
            {
                Label = "Status",
                Value = string.IsNullOrWhiteSpace(filter.ShipmentStatus) ? "Pending" : filter.ShipmentStatus.Trim()
            });

            if (!string.IsNullOrWhiteSpace(filter.SearchTerm))
                list.Add(new PendingJobExportFilterItemDto { Label = "Search", Value = filter.SearchTerm.Trim() });

            return list;
        }

        private static void SetInvoiceValueCell(IXLCell cell, decimal? val)
        {
            if (val.HasValue)
            {
                cell.Value = val.Value;
                cell.Style.NumberFormat.Format = "#,##0.00";
            }
            else
            {
                cell.Value = string.Empty;
            }
        }

        private static (string DateUse, DateTime? FromDate, DateTime? ToDate) ParseDates(string? fromStr, string? toStr)
        {
            var formats = new[] { "dd/MM/yyyy", "yyyy-MM-dd", "MM/dd/yyyy", "dd-MM-yyyy" };
            bool hasFrom = DateTime.TryParseExact((fromStr ?? "").Trim(), formats, CultureInfo.InvariantCulture, DateTimeStyles.None, out var fromDt)
                        || DateTime.TryParse((fromStr ?? "").Trim(), CultureInfo.InvariantCulture, DateTimeStyles.None, out fromDt);
            bool hasTo = DateTime.TryParseExact((toStr ?? "").Trim(), formats, CultureInfo.InvariantCulture, DateTimeStyles.None, out var toDt)
                      || DateTime.TryParse((toStr ?? "").Trim(), CultureInfo.InvariantCulture, DateTimeStyles.None, out toDt);

            if (hasFrom && hasTo)
            {
                return ("Y", fromDt.Date, toDt.Date.AddDays(1).AddTicks(-1));
            }
            return ("N", null, null);
        }

        private byte[]? TryLoadLogoBytes()
        {
            if (_webHostEnvironment == null || string.IsNullOrWhiteSpace(_webHostEnvironment.WebRootPath))
                return null;

            var candidates = new[]
            {
                Path.Combine(_webHostEnvironment.WebRootPath, "images", "Formosa.png"),
                Path.Combine(_webHostEnvironment.WebRootPath, "images", "logo.png")
            };

            foreach (var path in candidates)
            {
                if (File.Exists(path))
                {
                    return File.ReadAllBytes(path);
                }
            }
            return null;
        }

        private static void AddPdfCell(TableDescriptor table, string text, string bg, bool bold = false, bool alignCenter = false, bool alignRight = false)
        {
            var cell = table.Cell()
                .Background(bg)
                .Border(0.5f)
                .BorderColor("#E2E8F0")
                .Padding(2f)
                .AlignMiddle();

            if (alignCenter) cell = cell.AlignCenter();
            else if (alignRight) cell = cell.AlignRight();

            var t = cell.Text(text ?? string.Empty).FontSize(5.5f);
            if (bold) t.Bold();
        }

        private static int GetOrdinal(SqlDataReader reader, string name)
        {
            for (int i = 0; i < reader.FieldCount; i++)
            {
                if (string.Equals(reader.GetName(i), name, StringComparison.OrdinalIgnoreCase))
                    return i;
            }
            return -1;
        }

        private static string ReadString(SqlDataReader reader, int ordinal)
        {
            if (ordinal < 0 || reader.IsDBNull(ordinal)) return string.Empty;
            return Convert.ToString(reader.GetValue(ordinal))?.Trim() ?? string.Empty;
        }

        private static decimal? ReadDecimal(SqlDataReader reader, int ordinal)
        {
            if (ordinal < 0 || reader.IsDBNull(ordinal)) return null;
            return decimal.TryParse(Convert.ToString(reader.GetValue(ordinal)), NumberStyles.Any, CultureInfo.InvariantCulture, out var d) ? d : null;
        }

        private static long GetLong(SqlDataReader reader, int ordinal)
        {
            if (ordinal < 0 || reader.IsDBNull(ordinal)) return 0;
            return Convert.ToInt64(reader.GetValue(ordinal));
        }

        private static int GetInt(SqlDataReader reader, string colName)
        {
            int ord = GetOrdinal(reader, colName);
            if (ord < 0 || reader.IsDBNull(ord)) return 0;
            return Convert.ToInt32(reader.GetValue(ord));
        }
    }
}
