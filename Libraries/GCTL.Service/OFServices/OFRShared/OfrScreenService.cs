using System.Data;
using System.Globalization;
using System.Text.Json;
using Dapper;
using GCTL.Core.DataTables;
using GCTL.Core.Helpers;
using GCTL.Core.ViewModels.OFRSection.OFRShared;
using Microsoft.Data.SqlClient;

namespace GCTL.Service.OFServices.OFRShared
{
    /// <summary>
    /// Shared by OFRApprovalService and OFRAdjustApprovalService.
    /// All rules (validation, saving, journal, narration) are in the stored procedures.
    /// </summary>
    public abstract class OfrScreenService : IOfrScreenService
    {
        private const int BusinessError = 50010;   // raised by usp_OFR_ApproveAndPost with a message for the user
        private const int MaxPageSize = 100;

        private static readonly string[] DateFormats = { "dd/MM/yyyy", "d/M/yyyy", "yyyy-MM-dd", "dd-MM-yyyy", "d-M-yyyy" };
        private static readonly JsonSerializerOptions JsonOptions = new() { PropertyNamingPolicy = JsonNamingPolicy.CamelCase };

        private readonly IDbConnection _db;
        private readonly string _screen;

        protected OfrScreenService(IDbConnection db, string screen)
        {
            _db = db;
            _screen = screen;
        }

        #region Grids
        public async Task<PaginationResponse<T>> GetGridAsync<T>(PaginationRequest request, bool approved, OfrGridFilterVM? filter = null)
        {
            int pageNumber = Math.Max(1, request.PageNumber);
            int pageSize = request.PageSize < 1 ? MaxPageSize : Math.Min(request.PageSize, MaxPageSize);

            using var result = await _db.QueryMultipleAsync("dbo.usp_OFR_GetGrid", new
            {
                Screen = _screen,
                Grid = approved ? "APPROVED" : "PENDING",
                PageNumber = pageNumber,
                PageSize = pageSize,
                request.SearchTerm,
                request.SortColumn,
                request.SortOrder,
                CustomerIds = filter?.CustomerId,
                ModeIds = filter?.ShipmentModeId,
                BranchIds = filter?.Branch,
                PortIds = filter?.Port,
                JobStatuses = filter?.JobStatus,
                DateFrom = ParseDate(filter?.DateFrom),
                DateTo = ParseDate(filter?.DateTo),
                OFRNo = filter?.EditOfrNo
            }, commandType: CommandType.StoredProcedure, commandTimeout: 60);

            var count = await result.ReadFirstAsync<GridCount>();
            var rows = (await result.ReadAsync<T>()).ToList();

            return new PaginationResponse<T>
            {
                Data = rows,
                TotalCount = count.TotalCount,
                FilteredCount = count.FilteredCount
            };
        }

        private sealed class GridCount
        {
            public int TotalCount { get; set; }
            public int FilteredCount { get; set; }
        }
        #endregion

        #region Load a job
        public async Task<OfrJobVM> GetJobAsync(string? ofrNo, string? jobNo)
        {
            using var result = await _db.QueryMultipleAsync("dbo.usp_OFR_GetDetails",
                new { Screen = _screen, OFRNo = ofrNo, JobNo = jobNo },
                commandType: CommandType.StoredProcedure);

            return new OfrJobVM
            {
                Header = await result.ReadFirstOrDefaultAsync<OfrJobHeaderVM>(),
                Lines = (await result.ReadAsync<OfrJobLineVM>()).ToList(),
                Accounts = (await result.ReadAsync<OfrAccountVM>()).ToList()
            };
        }
        #endregion

        #region Preview and save
        public async Task<OfrPostResultVM> PostAsync(OfrPostRequestVM model, bool preview, string? userName, string? ip, string? mac)
        {
            try
            {
                using var result = await _db.QueryMultipleAsync("dbo.usp_OFR_ApproveAndPost", new
                {
                    Screen = _screen,
                    model.OFRNo,
                    LinesJson = JsonSerializer.Serialize(model.Lines, JsonOptions),
                    UserName = userName,
                    VoucherDate = ParseDate(model.VoucherDate),
                    PreviewOnly = preview,
                    LIP = Left(ip, 50),
                    LMAC = Left(mac, 50)
                }, commandType: CommandType.StoredProcedure, commandTimeout: 120);

                var post = await result.ReadFirstAsync<OfrPostResultVM>();
                post.Lines = (await result.ReadAsync<OfrJournalLineVM>()).ToList();

                if (!preview)
                    GCTL.Service.Finance.VoucherEntry.VoucherEntryService.InvalidateSummaryCache();

                return post;
            }
            catch (SqlException ex) when (ex.Number == BusinessError)
            {
                return new OfrPostResultVM { Success = false, Message = ex.Message };
            }
        }
        #endregion

        #region Delete an approval
        public async Task<OfrPostResultVM> CancelAsync(IEnumerable<string> ofrNos)
        {
            try
            {
                var result = await _db.QueryFirstAsync<OfrPostResultVM>("dbo.usp_OFR_CancelApproval",
                    new { Screen = _screen, OFRNos = string.Join(",", ofrNos) },
                    commandType: CommandType.StoredProcedure, commandTimeout: 120);
                GCTL.Service.Finance.VoucherEntry.VoucherEntryService.InvalidateSummaryCache();
                return result;
            }
            catch (SqlException ex) when (ex.Number == BusinessError)
            {
                return new OfrPostResultVM { Success = false, Message = ex.Message };
            }
        }
        #endregion

        #region Voucher report and job ledger
        public async Task<OfrVoucherReportVM> GetVouchersAsync(string ofrNos, bool bothScreens)
        {
            using var result = await RunReportAsync("VOUCHER", bothScreens ? "BOTH" : _screen, ofrNos);
            var report = await ReadReportHeadAsync(result);
            var lines = (await result.ReadAsync<OfrJournalLineVM>()).ToLookup(x => x.VoucherEntryCodeNo);
            foreach (var voucher in report.Vouchers)
                voucher.Lines = lines[voucher.VoucherEntryCodeNo].ToList();
            return report;
        }

        public async Task<OfrVoucherReportVM> GetJobLedgerAsync(string ofrNo)
        {
            using var result = await RunReportAsync("LEDGER", "BOTH", ofrNo);
            var report = await ReadReportHeadAsync(result);
            report.Ledger = (await result.ReadAsync<OfrLedgerLineVM>()).ToList();
            return report;
        }

        private Task<SqlMapper.GridReader> RunReportAsync(string type, string screen, string ofrNos) =>
            _db.QueryMultipleAsync("dbo.Rpt_proc_OFRVoucherReport",
                new { ReportType = type, Screen = screen, OFRNos = ofrNos },
                commandType: CommandType.StoredProcedure, commandTimeout: 60);

        private static async Task<OfrVoucherReportVM> ReadReportHeadAsync(SqlMapper.GridReader result)
        {
            var report = await result.ReadFirstOrDefaultAsync<OfrVoucherReportVM>() ?? new OfrVoucherReportVM();
            report.Vouchers = (await result.ReadAsync<OfrVoucherVM>()).ToList();
            foreach (var voucher in report.Vouchers)
                voucher.AmountInWords = NumberToWordsHelper.ConvertToTakaWords(voucher.TotalDebit);
            return report;
        }
        #endregion

        #region Helpers
        private static DateTime? ParseDate(string? text) =>
            DateTime.TryParseExact(text?.Trim(), DateFormats, CultureInfo.InvariantCulture, DateTimeStyles.None, out var date) ? date : null;

        private static string? Left(string? text, int length) =>
            text is { Length: > 0 } && text.Length > length ? text[..length] : text;
        #endregion
    }
}
