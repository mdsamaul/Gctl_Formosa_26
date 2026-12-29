using System.Data;
using System.Globalization;
using System.Text.Json;
using Dapper;
using GCTL.Core.DataTables;
using GCTL.Core.Helpers;
using GCTL.Core.ViewModels.OFRSection.OFRShared;
using Microsoft.Data.SqlClient;

namespace GCTL.Service.Finance.AccountPosting
{
    /// <summary>
    /// Calls the stored procedures of Bill Entry and Payment Receive.
    /// All rules (validation, saving, journal, narration) are in SQL; this class only passes data.
    /// </summary>
    public static class AccountPosting
    {
        public const string Bill = "BILL";
        public const string Payment = "PAYMENT";

        private const int BusinessError = 50010;   // raised by the procedures with a message for the user
        private const int MaxPageSize = 100;
        private static readonly string[] DateFormats = { "dd/MM/yyyy", "d/M/yyyy", "yyyy-MM-dd", "dd-MM-yyyy", "d-M-yyyy" };

        #region Grid
        public static async Task<PaginationResponse<T>> PageAsync<T>(IDbConnection db, string procedure, PaginationRequest request, DynamicParameters parameters)
        {
            parameters.Add("PageNumber", Math.Max(1, request.PageNumber));
            parameters.Add("PageSize", request.PageSize < 1 ? MaxPageSize : Math.Min(request.PageSize, MaxPageSize));
            parameters.Add("SearchTerm", Left(request.SearchTerm, 200));
            parameters.Add("SortColumn", Left(request.SortColumn, 50));
            parameters.Add("SortOrder", request.SortOrder == "asc" ? "asc" : "desc");

            using var result = await db.QueryMultipleAsync(procedure, parameters, commandType: CommandType.StoredProcedure, commandTimeout: 60);
            var (total, filtered) = await result.ReadFirstAsync<(int, int)>();
            return new PaginationResponse<T> { Data = (await result.ReadAsync<T>()).ToList(), TotalCount = total, FilteredCount = filtered };
        }
        #endregion

        #region Preview, save and delete
        /// <param name="jsonName">name of the JSON parameter of the procedure</param>
        public static async Task<OfrPostResultVM> PostAsync(IDbConnection db, string procedure, string action, string jsonName, object data, PostingUser user)
        {
            var parameters = new DynamicParameters();
            parameters.Add("Action", action);
            parameters.Add(jsonName, JsonSerializer.Serialize(data));
            parameters.Add("UserName", Left(user.UserName, 50));
            parameters.Add("EmployeeID", Left(user.EmployeeId, 50));
            parameters.Add("CompanyCode", Left(user.CompanyCode, 50));
            parameters.Add("LIP", Left(user.IP, 50));
            parameters.Add("LMAC", Left(user.MAC, 50));

            try
            {
                using var result = await db.QueryMultipleAsync(procedure, parameters, commandType: CommandType.StoredProcedure, commandTimeout: 120);
                var post = await result.ReadFirstAsync<OfrPostResultVM>();
                if (!result.IsConsumed)
                    post.Lines = (await result.ReadAsync<OfrJournalLineVM>()).ToList();

                if (action != "PREVIEW")
                    VoucherEntry.VoucherEntryService.InvalidateSummaryCache();
                return post;
            }
            catch (SqlException ex) when (ex.Number == BusinessError)
            {
                return new OfrPostResultVM { Success = false, Message = ex.Message };
            }
        }
        #endregion

        #region Voucher report and bill ledger
        public static async Task<OfrVoucherReportVM> ReportAsync(IDbConnection db, string source, IEnumerable<string> keys, bool ledger)
        {
            using var result = await db.QueryMultipleAsync("dbo.Rpt_proc_VoucherReport",
                new { ReportType = ledger ? "LEDGER" : "VOUCHER", Source = source, KeysJson = JsonSerializer.Serialize(keys) },
                commandType: CommandType.StoredProcedure, commandTimeout: 60);

            var report = await result.ReadFirstOrDefaultAsync<OfrVoucherReportVM>() ?? new OfrVoucherReportVM();
            report.Vouchers = (await result.ReadAsync<OfrVoucherVM>()).ToList();
            foreach (var voucher in report.Vouchers)
                voucher.AmountInWords = NumberToWordsHelper.ConvertToTakaWords(voucher.TotalDebit);

            if (ledger)
            {
                report.Ledger = (await result.ReadAsync<OfrLedgerLineVM>()).ToList();
                return report;
            }

            var lines = (await result.ReadAsync<OfrJournalLineVM>()).ToLookup(x => x.VoucherEntryCodeNo);
            foreach (var voucher in report.Vouchers)
                voucher.Lines = lines[voucher.VoucherEntryCodeNo].ToList();
            return report;
        }
        #endregion

        #region Helpers
        public static DateTime? ParseDate(string? text)
        {
            if (string.IsNullOrWhiteSpace(text)) return null;
            text = text.Trim();
            if (text.Length > 10 && text[4] == '-') text = text[..10];      // ISO date with a time part
            return DateTime.TryParseExact(text, DateFormats, CultureInfo.InvariantCulture, DateTimeStyles.None, out var date) ? date : null;
        }

        private static string? Left(string? text, int length) =>
            text is { Length: > 0 } && text.Length > length ? text[..length] : text;
        #endregion
    }

    public record PostingUser(string? UserName, string? EmployeeId, string? CompanyCode, string? IP, string? MAC);
}
