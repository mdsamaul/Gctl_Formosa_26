using System.Data;
using Dapper;
using GCTL.Core.DataTables;
using GCTL.Core.ViewModels.ClearAndF.BillEntry;
using GCTL.Core.ViewModels.Common;
using GCTL.Service.Finance.AccountPosting;

namespace GCTL.Service.BillService
{
    /// <summary>
    /// Job Bill Entry Report. Filters, cards, grid and PDF all come from Rpt_proc_JobBillEntryReport,
    /// so they use the same rules and the same due amount.
    /// </summary>
    public class JobBillEntryReportService : IJobBillEntryReportService
    {
        private readonly IDbConnection _db;

        public JobBillEntryReportService(IDbConnection db)
        {
            _db = db;
        }

        #region Rpt_proc_JobBillEntryReport
        private Task<SqlMapper.GridReader> RunAsync(string mode, JobBillEntryReportFilterVM filter, int pageNumber = 1, int pageSize = -1) =>
            _db.QueryMultipleAsync("dbo.Rpt_proc_JobBillEntryReport", new
            {
                Mode = mode,
                FromDate = AccountPosting.ParseDate(filter.FromDate),
                ToDate = AccountPosting.ParseDate(filter.ToDate),
                filter.BranchCode,
                filter.ShipmentModes,
                filter.CustomerIds,
                filter.BillNos,
                filter.SelectedBillNos,
                filter.SearchTerm,
                PageNumber = pageNumber,
                PageSize = pageSize,
                filter.SortColumn,
                SortOrder = filter.SortOrder == "asc" ? "asc" : "desc"
            }, commandType: CommandType.StoredProcedure, commandTimeout: 180);

        public async Task<List<string>> GetBillNumbersAsync() =>
            (await GetFilterOptionsAsync(null, null)).BillNos;

        public async Task<JobBillEntryReportFilterOptionsDTO> GetFilterOptionsAsync(string? fromDate, string? toDate, string? branchCode = null, string? shipmentModes = null, string? customerIds = null)
        {
            var filter = new JobBillEntryReportFilterVM { FromDate = fromDate, ToDate = toDate, BranchCode = branchCode, ShipmentModes = shipmentModes, CustomerIds = customerIds };
            using var result = await RunAsync("OPTIONS", filter);
            return new JobBillEntryReportFilterOptionsDTO
            {
                Branches = (await result.ReadAsync<CommonSelectModel>()).ToList(),
                ShipmentModes = (await result.ReadAsync<CommonSelectModel>()).ToList(),
                Customers = (await result.ReadAsync<CommonSelectModel>()).ToList(),
                BillNos = (await result.ReadAsync<string>()).ToList()
            };
        }

        public async Task<JobBillEntryReportSummaryDTO> GetSummaryAsync(JobBillEntryReportFilterVM filter)
        {
            using var result = await RunAsync("SUMMARY", filter);
            return await result.ReadFirstAsync<JobBillEntryReportSummaryDTO>();
        }

        public async Task<PaginationResponse<JobBillEntryReportItemDTO>> GetGridDataAsync(JobBillEntryReportFilterVM filter)
        {
            int size = filter.Length ?? filter.PageSize;
            int page = filter.Length > 0 ? (filter.Start ?? 0) / size + 1 : Math.Max(1, filter.PageNumber);

            using var result = await RunAsync("GRID", filter, page, size);
            var (total, filtered) = await result.ReadFirstAsync<(int, int)>();
            return new PaginationResponse<JobBillEntryReportItemDTO>
            {
                Data = (await result.ReadAsync<JobBillEntryReportItemDTO>()).ToList(),
                TotalCount = total,
                FilteredCount = filtered
            };
        }

        public async Task GeneratePdfToStreamAsync(JobBillEntryReportFilterVM filter, System.IO.Stream outputStream)
        {
            var printModels = await PreparePrintModelsAsync(filter ?? new JobBillEntryReportFilterVM());
            JobBillPdfGenerator.GeneratePdfToStream(printModels, outputStream);
        }

        public async Task<byte[]> GeneratePdfAsync(JobBillEntryReportFilterVM filter)
        {
            using var ms = new System.IO.MemoryStream();
            await GeneratePdfToStreamAsync(filter, ms);
            return ms.ToArray();
        }

        private async Task<List<JobBillPrintVM>> PreparePrintModelsAsync(JobBillEntryReportFilterVM filter)
        {
            List<JobBillMasterSPDTO> masters;
            List<JobBillChargeSPDTO> charges;
            using (var result = await RunAsync("PRINT", filter))
            {
                masters = (await result.ReadAsync<JobBillMasterSPDTO>()).ToList();
                charges = (await result.ReadAsync<JobBillChargeSPDTO>()).ToList();
            }

            var chargeLookup = charges.ToLookup(c => (c.BillNo ?? string.Empty).Trim(), StringComparer.OrdinalIgnoreCase);

            return masters.AsParallel().AsOrdered().Select(b =>
            {
                var billNo = (b.BillNo ?? string.Empty).Trim();
                var billCharges = chargeLookup[billNo];

                var receiptableList = new List<JobBillPrintChargeItem>();
                var nonReceiptableList = new List<JobBillPrintChargeItem>();
                var transportList = new List<JobBillPrintChargeItem>();
                var agencyList = new List<JobBillPrintChargeItem>();

                foreach (var c in billCharges)
                {
                    var head = (c.ExpenseHead ?? string.Empty).Trim();
                    var amt = c.BillAmount;
                    if (amt <= 0 && string.IsNullOrWhiteSpace(head)) continue;

                    switch (c.IsReceiptable)
                    {
                        case 4:
                            receiptableList.Add(new JobBillPrintChargeItem { Particulars = head, Amount = amt });
                            break;
                        case 6:
                            nonReceiptableList.Add(new JobBillPrintChargeItem { Particulars = head, Amount = amt });
                            break;
                        case 7:
                            transportList.Add(new JobBillPrintChargeItem { Particulars = head, Amount = amt });
                            break;
                        case 2:
                        case 8:
                        case 9:
                            agencyList.Add(new JobBillPrintChargeItem { Particulars = head, Amount = amt });
                            break;
                    }
                }

                decimal recSub = receiptableList.Sum(x => x.Amount);
                decimal nonRecSub = nonReceiptableList.Sum(x => x.Amount);
                decimal transSub = transportList.Sum(x => x.Amount);
                decimal agencySub = agencyList.Sum(x => x.Amount);

                decimal grandTotal = b.BillAmount ?? (recSub + nonRecSub + transSub + agencySub);
                decimal deductions = b.SpecialDiscount ?? 0m;
                decimal netDue = grandTotal - deductions;

                return new JobBillPrintVM
                {
                    CompanyName = b.CompanyName,
                    CompanyAddress = b.CompanyAddress,
                    BillNo = b.BillNo,
                    BillDate = b.BillDate,
                    JobNo = b.JobNo,
                    CustomerName = b.CustomerName,
                    CustomerAddress = b.CustomerAddress,
                    MaterialDescription = b.MaterialDescription,
                    Quantity = b.Quantity,
                    PackingQuantity = b.PackingQuantity,
                    BlNo = b.BlNo,
                    BlDate = b.BlDate,
                    BeNo = b.BeNo,
                    BeDate = b.BeDate,
                    Weight = b.Weight,
                    InvoiceNo = b.InvoiceNo,
                    InvoiceDate = b.InvoiceDate,
                    ExpNo = b.ExpNo,
                    ExpDate = b.ExpDate,
                    HawbNo = b.HawbNo,
                    Destination = b.Destination,
                    DocRecvDate = b.DocRecvDate,
                    ArrivalDate = b.ArrivalDate,
                    DeliveryDate = b.DeliveryDate,
                    LcNo = b.LcNo,
                    LcDate = b.LcDate,
                    Currency = b.Currency,
                    InvoiceValue = b.InvoiceValue,
                    AssessableValue = b.AssessableValue,
                    ReceiptableItems = receiptableList,
                    ReceiptableSubtotal = recSub,
                    NonReceiptableItems = nonReceiptableList,
                    NonReceiptableSubtotal = nonRecSub,
                    TransportItems = transportList,
                    TransportSubtotal = transSub,
                    AgencyCommissionItems = agencyList,
                    AgencyCommissionSubtotal = agencySub,
                    TotalAmount = grandTotal,
                    Deductions = deductions > 0 ? deductions : null,
                    NetDue = netDue,
                    Remarks = b.Remarks ?? string.Empty,
                    InWords = JobBillPdfGenerator.ConvertToWords(netDue)
                };
            }).ToList();
        }
        #endregion

        private class JobBillMasterSPDTO
        {
            public string CompanyName { get; set; } = string.Empty;
            public string CompanyAddress { get; set; } = string.Empty;
            public string BillNo { get; set; } = string.Empty;
            public string BillDate { get; set; } = string.Empty;
            public string JobNo { get; set; } = string.Empty;
            public string CustomerName { get; set; } = string.Empty;
            public string CustomerAddress { get; set; } = string.Empty;
            public string MaterialDescription { get; set; } = string.Empty;
            public string Quantity { get; set; } = string.Empty;
            public string PackingQuantity { get; set; } = string.Empty;
            public string Weight { get; set; } = string.Empty;
            public string BlNo { get; set; } = string.Empty;
            public string BlDate { get; set; } = string.Empty;
            public string BeNo { get; set; } = string.Empty;
            public string BeDate { get; set; } = string.Empty;
            public string InvoiceNo { get; set; } = string.Empty;
            public string InvoiceDate { get; set; } = string.Empty;
            public string ExpNo { get; set; } = string.Empty;
            public string ExpDate { get; set; } = string.Empty;
            public string HawbNo { get; set; } = string.Empty;
            public string Destination { get; set; } = string.Empty;
            public string DocRecvDate { get; set; } = string.Empty;
            public string ArrivalDate { get; set; } = string.Empty;
            public string DeliveryDate { get; set; } = string.Empty;
            public string LcNo { get; set; } = string.Empty;
            public string LcDate { get; set; } = string.Empty;
            public string Currency { get; set; } = "USD";
            public decimal? InvoiceValue { get; set; }
            public decimal? AssessableValue { get; set; }
            public decimal? BillAmount { get; set; }
            public decimal? SpecialDiscount { get; set; }
            public string Remarks { get; set; } = string.Empty;
        }

        private class JobBillChargeSPDTO
        {
            public string BillNo { get; set; } = string.Empty;
            public string ExpenseHead { get; set; } = string.Empty;
            public decimal BillAmount { get; set; }
            public int IsReceiptable { get; set; }
        }
    }
}
