using System;
using System.Collections.Generic;
using System.Data;
using System.Linq;
using System.Threading.Tasks;
using Dapper;
using GCTL.Core.ViewModels;
using GCTL.Core.ViewModels.Finance.TrialBalance;
using GCTL.Data.Models;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Caching.Memory;
using QuestPDF.Fluent;

namespace GCTL.Service.Finance.TrialBalance
{
    public class TrialBalanceService : ITrialBalanceService
    {
        private readonly IDbConnection _dbConnection;
        private readonly GCTL_ERP_DBContext _context;
        private readonly Microsoft.Extensions.Caching.Memory.IMemoryCache? _cache;
        private static readonly TimeSpan DataCacheDuration = TimeSpan.FromMinutes(1);
        private static readonly TimeSpan FileCacheDuration = TimeSpan.FromMinutes(1);

        public TrialBalanceService(
            IDbConnection dbConnection,
            GCTL_ERP_DBContext context,
            Microsoft.Extensions.Caching.Memory.IMemoryCache? cache = null)
        {
            _dbConnection = dbConnection;
            _context = context;
            _cache = cache;
        }

        #region Cache helpers
        private static string DataKey(TrialBalanceFilterVM f)
        {
            var branch = (f.BranchCode == "All" || string.IsNullOrEmpty(f.BranchCode)) ? "" : f.BranchCode.Trim();
            return string.Join("|", "TrialBalance", (f.Main_CompanyCode ?? "").Trim(), branch,
                f.FromDate?.ToString("yyyyMMdd"), f.ToDate?.ToString("yyyyMMdd"));
        }

        private static TrialBalanceFilterVM CopyFilter(TrialBalanceFilterVM f) => new()
        {
            Main_CompanyCode = f.Main_CompanyCode,
            BranchCode = f.BranchCode,
            FromDate = f.FromDate,
            ToDate = f.ToDate,
            Level = f.Level
        };

        /// <summary>
        /// Cached for 5 minutes per (company, branch, from, to) — Level only affects display, so all
        /// levels share one SP run. Each caller gets its own shallow copy with its own Filter,
        /// because PDF generation overwrites Filter/CompanyName/Companies/Branches on the report.
        /// </summary>
        public async Task<TrialBalanceReportVM> GetTrialBalanceReportAsync(TrialBalanceFilterVM filter)
        {
            filter ??= new TrialBalanceFilterVM();
            TrialBalanceReportVM data;

            if (_cache == null)
            {
                data = await LoadTrialBalanceReportAsync(CopyFilter(filter));
            }
            else
            {
                var key = DataKey(filter);
                var loadFilter = CopyFilter(filter);
                // No Task.Run: the fallback path uses the scoped DbContext
                var lazy = Microsoft.Extensions.Caching.Memory.CacheExtensions.GetOrCreate(_cache, key, entry =>
                {
                    entry.AbsoluteExpirationRelativeToNow = DataCacheDuration;
                    return new Lazy<Task<TrialBalanceReportVM>>(async () =>
                    {
                        var sw = System.Diagnostics.Stopwatch.StartNew();
                        var r = await LoadTrialBalanceReportAsync(loadFilter);
                        Console.WriteLine($"[Finance.TrialBalanceService] {r.Items.Count} row(s) in {sw.ElapsedMilliseconds} ms");
                        return r;
                    }, System.Threading.LazyThreadSafetyMode.ExecutionAndPublication);
                })!;
                try
                {
                    data = await lazy.Value;
                    if (data.Items.Count == 0) _cache.Remove(key); // don't keep empty/failed loads
                }
                catch
                {
                    _cache.Remove(key);
                    throw;
                }
            }

            return new TrialBalanceReportVM
            {
                Filter = CopyFilter(filter),
                Summary = data.Summary,
                Items = data.Items,
                RawItems = data.RawItems,
                Companies = data.Companies,
                Branches = data.Branches,
                CompanyName = data.CompanyName
            };
        }
        #endregion

        public async Task<TrialBalanceReportVM> GetInitialViewModelAsync()
        {
            var filter = new TrialBalanceFilterVM();
            var companies = await GetCompaniesAsync();
            var firstOrg = companies.FirstOrDefault();
            if (firstOrg != null && !string.IsNullOrWhiteSpace(firstOrg.Code))
            {
                filter.Main_CompanyCode = firstOrg.Code;
            }

            var report = new TrialBalanceReportVM
            {
                Filter = filter,
                Companies = companies,
                Branches = await GetBranchesAsync(filter.Main_CompanyCode)
            };

            if (firstOrg != null && !string.IsNullOrWhiteSpace(firstOrg.Name))
            {
                report.CompanyName = firstOrg.Name;
            }

            return report;
        }

        private async Task<TrialBalanceReportVM> LoadTrialBalanceReportAsync(TrialBalanceFilterVM filter)
        {
            var report = new TrialBalanceReportVM
            {
                Filter = filter
            };

            var branchParam = (filter.BranchCode == "All" || string.IsNullOrEmpty(filter.BranchCode)) ? string.Empty : filter.BranchCode;
            var companyParam = filter.Main_CompanyCode ?? string.Empty;

            if (!string.IsNullOrEmpty(companyParam) && companyParam.Length < 3 && int.TryParse(companyParam, out var cNum))
            {
                companyParam = cNum.ToString("D3");
            }

            var parameters = new DynamicParameters();
            parameters.Add("@Main_CompanyCode", companyParam);
            parameters.Add("@BranchCode", branchParam);
            parameters.Add("@FromDate", filter.FromDate);
            parameters.Add("@ToDate", filter.ToDate);

            List<TrialBalanceSpResultDto> spList = new List<TrialBalanceSpResultDto>();
            try
            {
                var connStr = _context.Database.GetConnectionString();
                using var conn = !string.IsNullOrEmpty(connStr)
                    ? new Microsoft.Data.SqlClient.SqlConnection(connStr)
                    : (_dbConnection as Microsoft.Data.SqlClient.SqlConnection ?? new Microsoft.Data.SqlClient.SqlConnection(_context.Database.GetDbConnection().ConnectionString));

                if (conn.State != ConnectionState.Open)
                {
                    await conn.OpenAsync();
                }

                var results = await conn.QueryAsync<TrialBalanceSpResultDto>(
                    "Rpt_proc_TrialBalanceReportF2",
                    parameters,
                    commandType: CommandType.StoredProcedure,
                    commandTimeout: 300
                );
                spList = results.ToList();
            }
            catch (Exception ex)
            {
                System.Diagnostics.Debug.WriteLine($"SP TrialBalance error: {ex.Message}");
                Console.WriteLine($"SP TrialBalance error: {ex}");
                spList = new List<TrialBalanceSpResultDto>();
            }

            report.RawItems = spList;

            // Map hierarchical roll-up (Levels 1 to 5) directly from Stored Procedure
            if (spList.Any())
            {
                report.Items = spList
                    .Where(x => x.Level >= 1 && x.Level <= 5)
                    .Select(x => new TrialBalanceHierarchyItemDto
                    {
                        Code = x.Code,
                        Name = x.ParticularName,
                        Level = x.Level,
                        ParentCode = x.ParentCode,
                        OpeningDebit = x.OpeningDebit,
                        OpeningCredit = x.OpeningCredit,
                        PeriodDebit = x.PeriodDebit,
                        PeriodCredit = x.PeriodCredit,
                        ClosingDebit = x.ClosingDebit,
                        ClosingCredit = x.ClosingCredit
                    })
                    .ToList();

                var grandTotal = spList.FirstOrDefault(x => x.Level == 0 || (x.ParticularName ?? "").Contains("Grand Total"));
                if (grandTotal != null)
                {
                    report.Summary.TotalOpeningDebit = grandTotal.OpeningDebit;
                    report.Summary.TotalOpeningCredit = grandTotal.OpeningCredit;
                    report.Summary.TotalPeriodDebit = grandTotal.PeriodDebit;
                    report.Summary.TotalPeriodCredit = grandTotal.PeriodCredit;
                    report.Summary.TotalClosingDebit = grandTotal.ClosingDebit;
                    report.Summary.TotalClosingCredit = grandTotal.ClosingCredit;
                    report.Summary.Difference = Math.Abs(grandTotal.ClosingDebit - grandTotal.ClosingCredit);
                }
                else
                {
                    var l1 = report.Items.Where(x => x.Level == 1).ToList();
                    report.Summary.TotalOpeningDebit = l1.Sum(x => x.OpeningDebit);
                    report.Summary.TotalOpeningCredit = l1.Sum(x => x.OpeningCredit);
                    report.Summary.TotalPeriodDebit = l1.Sum(x => x.PeriodDebit);
                    report.Summary.TotalPeriodCredit = l1.Sum(x => x.PeriodCredit);
                    report.Summary.TotalClosingDebit = l1.Sum(x => x.ClosingDebit);
                    report.Summary.TotalClosingCredit = l1.Sum(x => x.ClosingCredit);
                    report.Summary.Difference = Math.Abs(report.Summary.TotalClosingDebit - report.Summary.TotalClosingCredit);
                }
            }

            return report;
        }

        public async Task<List<CommonSelectVM>> GetCompaniesAsync()
        {
            try
            {
                return await _context.CoreCompanies
                    .OrderBy(c => c.CompanyName)
                    .Select(o => new CommonSelectVM
                    {
                        Id = 1,
                        Code = o.CompanyCode,
                        Name = o.CompanyName
                    }).ToListAsync();
            }
            catch
            {
                return new List<CommonSelectVM>
                {
                    new() { Id = 1, Code = "001", Name = "Formosa Logistics Limited" }
                };
            }
        }

        public async Task<List<CommonSelectVM>> GetBranchesAsync(string? companyCode = null)
        {
            try
            {
                var query = _context.CoreBranches.AsQueryable();
                if (!string.IsNullOrEmpty(companyCode) && companyCode != "0" && companyCode != "All")
                {
                    query = query.Where(b => b.CompanyCode == companyCode);
                }

                return await query
                    .OrderBy(b => b.BranchName)
                    .Select(b => new CommonSelectVM
                    {
                        Id = (int)b.AutoId,
                        Code = b.BranchCode,
                        Name = b.BranchName
                    }).ToListAsync();
            }
            catch
            {
                return new List<CommonSelectVM>();
            }
        }

        /// <summary>
        /// Cached PDF (same filter + level within 5 minutes returns instantly). Data and the
        /// company/branch names are loaded on the request thread (scoped DbContext); the PDF itself
        /// is rendered on a thread-pool thread.
        /// </summary>
        public async Task<byte[]> GeneratePdfAsync(TrialBalanceFilterVM filter)
        {
            filter ??= new TrialBalanceFilterVM();
            if (_cache == null) return await BuildPdfAsync(filter);

            var key = "FILE|PDF|L" + filter.Level + "|" + DataKey(filter);
            if (_cache.TryGetValue(key, out byte[]? cached) && cached != null)
            {
                return cached;
            }

            var sw = System.Diagnostics.Stopwatch.StartNew();
            var bytes = await BuildPdfAsync(filter);
            _cache.Set(key, bytes, FileCacheDuration);
            Console.WriteLine($"[Finance.TrialBalanceService] PDF ready in {sw.ElapsedMilliseconds} ms ({bytes.Length / 1024} KB)");
            return bytes;
        }

        private async Task<byte[]> BuildPdfAsync(TrialBalanceFilterVM filter)
        {
            var report = await GetTrialBalanceReportAsync(filter);
            report.Companies = await GetCompaniesAsync();
            report.Branches = await GetBranchesAsync(filter.Main_CompanyCode);

            if (!string.IsNullOrEmpty(filter.Main_CompanyCode))
            {
                var comp = report.Companies.FirstOrDefault(c => c.Code == filter.Main_CompanyCode);
                if (comp != null && !string.IsNullOrWhiteSpace(comp.Name))
                {
                    report.CompanyName = comp.Name;
                }
            }

            var branchParam = filter.BranchCode;
            if (!string.IsNullOrEmpty(branchParam) && branchParam != "All")
            {
                var br = report.Branches.FirstOrDefault(b => b.Code == branchParam);
                if (br != null && !string.IsNullOrWhiteSpace(br.Name))
                {
                    report.Filter.BranchCode = br.Name;
                }
            }

            var doc = new TrialBalancePdf(report);
            return await Task.Run(() => doc.GeneratePdf());
        }
    }
}
