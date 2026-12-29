using System;
using System.Collections.Generic;
using System.Data;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using ClosedXML.Excel;
using Dapper;
using GCTL.Core.Data;
using GCTL.Core.ViewModels.Common;
using GCTL.Core.ViewModels.JobWiseReconcileStatement;
using GCTL.Data.Models;
using Microsoft.Data.SqlClient;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Configuration;

namespace GCTL.Service.JobWiseReconcileStatement
{
    public class JobWiseReconcileStatementService : IJobWiseReconcileStatementService
    {
        #region Private Fields
        private readonly IRepository<SalesCustomer> _customerRepo;
        private readonly IRepository<CfDefExpenseType> _shipmentModeRepo;
        private readonly IRepository<CfBillEntry> _billEntryRepo;
        private readonly string _connectionString;
        private readonly Microsoft.Extensions.Caching.Memory.IMemoryCache? _cache;
        private static readonly TimeSpan DataCacheDuration = TimeSpan.FromMinutes(1);
        private static readonly TimeSpan FileCacheDuration = TimeSpan.FromMinutes(1);
        #endregion

        #region Constructor
        public JobWiseReconcileStatementService(
            IRepository<SalesCustomer> customerRepo,
            IRepository<CfDefExpenseType> shipmentModeRepo,
            IRepository<CfBillEntry> billEntryRepo,
            IConfiguration configuration,
            Microsoft.Extensions.Caching.Memory.IMemoryCache? cache = null)
        {
            _cache = cache;
            _customerRepo = customerRepo;
            _shipmentModeRepo = shipmentModeRepo;
            _billEntryRepo = billEntryRepo;
            _connectionString = configuration.GetConnectionString("connection")
                ?? configuration.GetConnectionString("DefaultConnection")
                ?? string.Empty;
        }
        #endregion

        #region Filter Options & Cascading
        public async Task<JobWiseReconcileFilterOptionsVM> GetFilterOptionsAsync()
        {
            var vm = new JobWiseReconcileFilterOptionsVM();

            try
            {
                await using var conn = new SqlConnection(_connectionString);
                var branches = (await conn.QueryAsync<dynamic>(
                    "SELECT BranchCode, BranchName FROM Core_Branch WHERE BranchCode IS NOT NULL ORDER BY BranchName")).ToList();
                vm.Branches = branches.Select(b => new CommonSelectModel
                {
                    Code = (string)(b.BranchCode ?? ""),
                    Name = (string)(b.BranchName ?? b.BranchCode ?? "")
                }).ToList();
            }
            catch (Exception ex)
            {
                Console.WriteLine($"Error fetching Branches: {ex.Message}");
            }

            try
            {
                vm.ShipmentModes = await _shipmentModeRepo.All()
                    .Where(x => !string.IsNullOrEmpty(x.ExpenseTypeId) && !string.IsNullOrEmpty(x.ExpenseType))
                    .OrderBy(x => x.ExpenseTypeId)
                    .Select(x => new CommonSelectModel
                    {
                        Code = x.ExpenseTypeId,
                        Name = x.ExpenseType
                    })
                    .ToListAsync();
            }
            catch (Exception ex)
            {
                Console.WriteLine($"Error fetching ShipmentModes: {ex.Message}");
            }

            try
            {
                vm.Customers = await _customerRepo.All()
                    .Where(x => !string.IsNullOrEmpty(x.CustomerId) && !string.IsNullOrEmpty(x.CustomerName))
                    .OrderBy(x => x.CustomerId)
                    .Select(x => new CommonSelectModel
                    {
                        Code = x.CustomerId,
                        Name = x.CustomerName
                    })
                    .ToListAsync();
            }
            catch (Exception ex)
            {
                Console.WriteLine($"Error fetching Customers: {ex.Message}");
            }

            try
            {
                vm.JobNos = await _billEntryRepo.All()
                    .Where(x => !string.IsNullOrEmpty(x.JobNo))
                    .Select(x => x.JobNo)
                    .Distinct()
                    .OrderByDescending(x => x)
                    .Take(100)
                    .ToListAsync();
            }
            catch (Exception ex)
            {
                Console.WriteLine($"Error fetching default JobNos: {ex.Message}");
            }

            return vm;
        }

        public async Task<List<string>> GetJobNosAsync(string? expenseTypeId, string? customerId, string? fromDate, string? toDate)
        {
            try
            {
                var query = _billEntryRepo.All().Where(x => !string.IsNullOrEmpty(x.JobNo));

                if (!string.IsNullOrWhiteSpace(expenseTypeId))
                {
                    query = query.Where(x => x.ExpenseTypeId == expenseTypeId.Trim());
                }

                if (!string.IsNullOrWhiteSpace(customerId))
                {
                    query = query.Where(x => x.CustomerId == customerId.Trim());
                }

                var dFrom = ParseDate(fromDate);
                if (dFrom.HasValue)
                {
                    query = query.Where(x => x.BillDate >= dFrom.Value);
                }

                var dTo = ParseDate(toDate);
                if (dTo.HasValue)
                {
                    var dToInclusive = dTo.Value.Date.AddDays(1).AddTicks(-1);
                    query = query.Where(x => x.BillDate <= dToInclusive);
                }

                return await query
                    .Select(x => x.JobNo)
                    .Distinct()
                    .OrderByDescending(x => x)
                    .Take(200)
                    .ToListAsync();
            }
            catch (Exception ex)
            {
                Console.WriteLine($"Error in GetJobNosAsync: {ex.Message}");
                return new List<string>();
            }
        }
        #endregion

        #region Report Data Execution
        private static string DataKey(JobWiseReconcileStatementFilterVM f)
        {
            var from = ParseDate(f.FromDate) ?? DateTime.Today.AddMonths(-3);
            var to = ParseDate(f.ToDate) ?? DateTime.Today;
            return string.Join("|", "JobWiseReconcile", f.ExpenseTypeId?.Trim(), from.ToString("yyyyMMdd"), to.ToString("yyyyMMdd"),
                f.CustomerId?.Trim(), f.JobNo?.Trim(), f.BranchCode?.Trim(), f.WithAdmistCost ? "1" : "0");
        }

        /// <summary>
        /// Cached: grid reloads and Excel export with the same filter reuse one SP run for 5 minutes;
        /// concurrent requests share the same in-flight load. Results are read-only after build.
        /// </summary>
        public async Task<JobWiseReconcileReportResultVM> GetReportDataAsync(JobWiseReconcileStatementFilterVM filter)
        {
            filter ??= new JobWiseReconcileStatementFilterVM();
            var copy = new JobWiseReconcileStatementFilterVM
            {
                ExpenseTypeId = filter.ExpenseTypeId,
                FromDate = filter.FromDate,
                ToDate = filter.ToDate,
                CustomerId = filter.CustomerId,
                JobNo = filter.JobNo,
                BranchCode = filter.BranchCode,
                WithAdmistCost = filter.WithAdmistCost,
                ExportFormat = filter.ExportFormat
            };
            if (_cache == null) return await LoadReportDataAsync(copy);

            var key = DataKey(copy);
            var lazy = Microsoft.Extensions.Caching.Memory.CacheExtensions.GetOrCreate(_cache, key, entry =>
            {
                entry.AbsoluteExpirationRelativeToNow = DataCacheDuration;
                return new Lazy<Task<JobWiseReconcileReportResultVM>>(() => Task.Run(() => LoadReportDataAsync(copy)),
                    System.Threading.LazyThreadSafetyMode.ExecutionAndPublication);
            })!;

            try
            {
                var result = await lazy.Value;
                if (result.Headers.Count == 0) _cache.Remove(key); // don't hold on to failed/empty loads
                return result;
            }
            catch
            {
                _cache.Remove(key);
                throw;
            }
        }

        private async Task<JobWiseReconcileReportResultVM> LoadReportDataAsync(JobWiseReconcileStatementFilterVM filter)
        {
            var sw = System.Diagnostics.Stopwatch.StartNew();
            var result = new JobWiseReconcileReportResultVM();

            try
            {
                await using var conn = new SqlConnection(_connectionString);
                await conn.OpenAsync();

                var fromDate = ParseDate(filter.FromDate) ?? DateTime.Today.AddMonths(-3);
                var toDate = ParseDate(filter.ToDate) ?? DateTime.Today;

                SqlCommand CreateCmd(string procName)
                {
                    var c = conn.CreateCommand();
                    c.CommandText = procName;
                    c.CommandType = CommandType.StoredProcedure;
                    c.CommandTimeout = 300;
                    c.Parameters.Add(new SqlParameter("@ExpenseTypeID", SqlDbType.NVarChar, -1) { Value = (object?)filter.ExpenseTypeId ?? DBNull.Value });
                    c.Parameters.Add(new SqlParameter("@FromDate", SqlDbType.DateTime) { Value = fromDate });
                    c.Parameters.Add(new SqlParameter("@ToDate", SqlDbType.DateTime) { Value = toDate });
                    c.Parameters.Add(new SqlParameter("@CustomerId", SqlDbType.NVarChar, -1) { Value = (object?)filter.CustomerId ?? DBNull.Value });
                    c.Parameters.Add(new SqlParameter("@JobNo", SqlDbType.NVarChar, -1) { Value = (object?)filter.JobNo ?? DBNull.Value });
                    c.Parameters.Add(new SqlParameter("@BranchCode", SqlDbType.NVarChar, -1) { Value = (object?)filter.BranchCode ?? DBNull.Value });
                    return c;
                }

                if (filter.WithAdmistCost)
                {
                    // Dedicated Stored Procedure for Admin Cost statement matching legacy ERP design
                    await using var cmd = CreateCmd("dbo.Rpt_Proc_JobwiseReconcileStatement");
                    await using var reader = await cmd.ExecuteReaderAsync();
                    var dt = new DataTable();
                    dt.Load(reader);
                    result = LoadReportDataFromDataTableWithAdminCost(dt);
                }
                else
                {
                    try
                    {
                        // Fast path: SP returns long-format rows; pivoted directly in C# into the report result
                        // without intermediate DataTable allocations. Filtered natively by BranchCode.
                        await using var cmd = CreateCmd("dbo.Rpt_Proc_JobwiseReconcileStatementLong");
                        await using var reader = await cmd.ExecuteReaderAsync();
                        result = await BuildReportResultFromLongSpAsync(reader);
                    }
                    catch (SqlException ex) when (ex.Number == 2812) // stored procedure not found -> fallback to old pivot SP
                    {
                        await using var cmd = CreateCmd("dbo.Rpt_Proc_JobwiseReconcileStatementActual");
                        await using var reader = await cmd.ExecuteReaderAsync();
                        var dt = new DataTable();
                        dt.Load(reader);
                        result = LoadReportDataFromDataTable(dt);
                    }
                }

                // Ensure RowsArray is populated if fallback was used
                if (result.RowsArray.Count == 0 && result.Rows.Count > 0)
                {
                    result.RowsArray = result.Rows.Select(row =>
                    {
                        var arr = new object?[result.Headers.Count];
                        for (int i = 0; i < result.Headers.Count; i++)
                        {
                            row.TryGetValue(result.Headers[i], out var v);
                            arr[i] = v;
                        }
                        return arr;
                    }).ToList();
                }
            }
            catch (Exception ex)
            {
                Console.WriteLine($"Error executing JobWiseReconcile report: {ex.Message}");
            }

            Console.WriteLine($"[JobWiseReconcileStatementService] {result.Rows.Count} job(s) x {result.Headers.Count} column(s) in {sw.ElapsedMilliseconds} ms");
            return result;
        }

        /// <summary>
        /// Reads the 3 result sets from Rpt_Proc_JobwiseReconcileStatementLong directly and builds
        /// the report result with zero intermediate DataTable overhead and direct decimal arithmetic.
        /// RS1 = HeadId, ExpenseHead (column order)
        /// RS2 = GroupId, JobNo, CustomerName, BillAmount (row order)
        /// RS3 = GroupId, HeadId, Amount
        /// </summary>
        private static async Task<JobWiseReconcileReportResultVM> BuildReportResultFromLongSpAsync(SqlDataReader reader)
        {
            var result = new JobWiseReconcileReportResultVM();

            // RS1: expense heads in column order
            var headIndex = new Dictionary<int, int>();
            var headNames = new List<string>();
            while (await reader.ReadAsync())
            {
                headIndex[reader.GetInt32(0)] = headNames.Count;
                headNames.Add(reader.GetString(1));
            }

            // RS2: one row per job group, already ordered by BillAmount DESC
            await reader.NextResultAsync();
            var groupIds = new List<int>();
            var jobNos = new List<string>();
            var customers = new List<string>();
            var billAmounts = new List<decimal>();
            var branchCodes = new List<string>();
            while (await reader.ReadAsync())
            {
                groupIds.Add(reader.GetInt32(0));
                jobNos.Add(reader.IsDBNull(1) ? string.Empty : reader.GetString(1));
                customers.Add(reader.IsDBNull(2) ? string.Empty : reader.GetString(2));
                billAmounts.Add(reader.IsDBNull(3) ? 0m : reader.GetDecimal(3));
                branchCodes.Add(reader.FieldCount > 4 && !reader.IsDBNull(4) ? reader.GetString(4) : "01");
            }

            int rowCount = groupIds.Count;
            int headCount = headNames.Count;

            // RS3: cell amounts
            await reader.NextResultAsync();
            var groupRow = new Dictionary<int, int>(rowCount);
            for (int i = 0; i < rowCount; i++) groupRow[groupIds[i]] = i;
            var cells = new decimal?[rowCount, headCount];
            while (await reader.ReadAsync())
            {
                if (groupRow.TryGetValue(reader.GetInt32(0), out int r) && headIndex.TryGetValue(reader.GetInt32(1), out int c))
                {
                    cells[r, c] = reader.IsDBNull(2) ? null : reader.GetDecimal(2);
                }
            }

            // Define Headers
            result.Headers.Add("JobNo");
            result.Headers.Add("CustomerName");
            result.Headers.Add("BillAmount");
            foreach (var h in headNames)
            {
                result.Headers.Add(h);
                result.ExpenseHeadColumns.Add(h);
            }
            result.Headers.Add("TotalExpense");
            result.Headers.Add("Profit");

            var colSums = new Dictionary<string, decimal>(result.Headers.Count);
            foreach (var h in result.Headers) colSums[h] = 0m;

            decimal totalRevenue = 0m;
            decimal totalExpense = 0m;
            decimal netProfit = 0m;

            result.Rows = new List<Dictionary<string, object>>(rowCount);
            result.RowsArray = new List<object?[]>(rowCount);

            for (int r = 0; r < rowCount; r++)
            {
                var rowDict = new Dictionary<string, object>(headCount + 6);
                var rowArr = new object?[headCount + 5];

                string jNo = jobNos[r];
                string cust = customers[r];
                decimal bAmt = billAmounts[r];

                rowDict["JobNo"] = jNo;
                rowArr[0] = jNo;

                rowDict["CustomerName"] = cust;
                rowArr[1] = cust;

                rowDict["BillAmount"] = bAmt;
                rowArr[2] = bAmt;

                colSums["BillAmount"] += bAmt;
                totalRevenue += bAmt;

                decimal rowExpense = 0m;
                for (int c = 0; c < headCount; c++)
                {
                    var v = cells[r, c];
                    if (v.HasValue)
                    {
                        decimal amt = v.Value;
                        rowDict[headNames[c]] = amt;
                        rowArr[3 + c] = amt;
                        colSums[headNames[c]] += amt;
                        rowExpense += amt;
                    }
                    else
                    {
                        rowDict[headNames[c]] = null!;
                        rowArr[3 + c] = null;
                    }
                }

                rowDict["TotalExpense"] = rowExpense;
                rowArr[headCount + 3] = rowExpense;
                colSums["TotalExpense"] += rowExpense;
                totalExpense += rowExpense;

                decimal profit = bAmt - rowExpense;
                rowDict["Profit"] = profit;
                rowArr[headCount + 4] = profit;
                colSums["Profit"] += profit;
                netProfit += profit;

                string bCode = r < branchCodes.Count ? branchCodes[r] : "01";
                rowDict["BranchCode"] = bCode;

                result.Rows.Add(rowDict);
                result.RowsArray.Add(rowArr);
            }

            result.Summary.TotalJobs = rowCount;
            result.Summary.TotalRevenue = totalRevenue;
            result.Summary.TotalExpense = totalExpense;
            result.Summary.NetProfit = netProfit;
            result.Summary.GpMargin = totalRevenue > 0 ? Math.Round(netProfit * 100m / totalRevenue, 2) : 0m;
            result.Summary.ColumnTotals = colSums;

            return result;
        }

        private static JobWiseReconcileReportResultVM LoadReportDataFromDataTable(DataTable dt)
        {
            var result = new JobWiseReconcileReportResultVM();
            if (dt.Columns.Count == 0) return result;

            foreach (DataColumn col in dt.Columns)
            {
                result.Headers.Add(col.ColumnName);
                if (!string.Equals(col.ColumnName, "JobNo", StringComparison.OrdinalIgnoreCase) &&
                    !string.Equals(col.ColumnName, "CustomerName", StringComparison.OrdinalIgnoreCase) &&
                    !string.Equals(col.ColumnName, "BillAmount", StringComparison.OrdinalIgnoreCase) &&
                    !string.Equals(col.ColumnName, "Revenue/ Total Bill", StringComparison.OrdinalIgnoreCase) &&
                    !string.Equals(col.ColumnName, "TotalExpense", StringComparison.OrdinalIgnoreCase) &&
                    !string.Equals(col.ColumnName, "Profit", StringComparison.OrdinalIgnoreCase))
                {
                    result.ExpenseHeadColumns.Add(col.ColumnName);
                }
            }

            decimal totalRevenue = 0m;
            decimal totalExpense = 0m;
            decimal netProfit = 0m;
            var colSums = new Dictionary<string, decimal>();
            foreach (var h in result.Headers) colSums[h] = 0m;

            foreach (DataRow row in dt.Rows)
            {
                var rowDict = new Dictionary<string, object>();
                foreach (DataColumn col in dt.Columns)
                {
                    var val = row[col];
                    if (val == DBNull.Value)
                    {
                        rowDict[col.ColumnName] = null!;
                    }
                    else
                    {
                        rowDict[col.ColumnName] = val;
                        if (val is decimal decVal) colSums[col.ColumnName] += decVal;
                        else if (decimal.TryParse(val.ToString(), out decimal numVal)) colSums[col.ColumnName] += numVal;
                    }
                }

                if (rowDict.TryGetValue("BillAmount", out var bAmtObj) && bAmtObj != null)
                {
                    if (bAmtObj is decimal bDec) totalRevenue += bDec;
                    else if (decimal.TryParse(bAmtObj.ToString(), out decimal bAmt)) totalRevenue += bAmt;
                }
                else if (rowDict.TryGetValue("Revenue/ Total Bill", out var revObj) && revObj != null)
                {
                    if (revObj is decimal rDec) totalRevenue += rDec;
                    else if (decimal.TryParse(revObj.ToString(), out decimal rev)) totalRevenue += rev;
                }

                if (rowDict.TryGetValue("TotalExpense", out var tExpObj) && tExpObj != null)
                {
                    if (tExpObj is decimal tDec) totalExpense += tDec;
                    else if (decimal.TryParse(tExpObj.ToString(), out decimal tExp)) totalExpense += tExp;
                }

                if (rowDict.TryGetValue("Profit", out var prfObj) && prfObj != null)
                {
                    if (prfObj is decimal pDec) netProfit += pDec;
                    else if (decimal.TryParse(prfObj.ToString(), out decimal prf)) netProfit += prf;
                }

                result.Rows.Add(rowDict);
            }

            result.Summary.TotalJobs = result.Rows.Count;
            result.Summary.TotalRevenue = totalRevenue;
            result.Summary.TotalExpense = totalExpense;
            result.Summary.NetProfit = netProfit;
            result.Summary.GpMargin = totalRevenue > 0 ? Math.Round(netProfit * 100m / totalRevenue, 2) : 0m;
            result.Summary.ColumnTotals = colSums;
            return result;
        }

        private static JobWiseReconcileReportResultVM LoadReportDataFromDataTableWithAdminCost(DataTable dt)
        {
            var result = new JobWiseReconcileReportResultVM
            {
                WithAdmistCost = true
            };
            if (dt.Columns.Count == 0) return result;

            var legacyFixedCols = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
            {
                "JobNo", "CustomerName", "BillAmount", "HQExpense",
                "BillReceivedByCash", "BillReceivedBankName", "BillReceivedByBank",
                "FreightForwarderName", "AdjsutmentAgainestFreightBill"
            };

            // Extract dynamic expense heads from legacy SP output
            var expenseCols = new List<string>();
            foreach (DataColumn col in dt.Columns)
            {
                if (!legacyFixedCols.Contains(col.ColumnName))
                {
                    expenseCols.Add(col.ColumnName);
                }
            }
            result.ExpenseHeadColumns = expenseCols;

            // Build canonical headers matching legacy excel layout
            result.Headers = new List<string>
            {
                "JobNo",
                "CustomerName",
                "Revenue/ Total Bill"
            };
            result.Headers.AddRange(expenseCols);
            result.Headers.AddRange(new[]
            {
                "TTL Opr. Exps",
                "GP",
                "H/O Common Exps",
                "Total Exps",
                "Profit/ (Loss)",
                "Bill Received by Cash",
                "Bank Acc.",
                "Bill Received by Bank",
                "Name of Freight Forwarder",
                "Adjustment against Freight Bill",
                "Total Received",
                "Dues/Outstanding"
            });

            decimal totalRevenue = 0m;
            decimal totalExpense = 0m;
            decimal netProfit = 0m;
            var colSums = new Dictionary<string, decimal>(StringComparer.OrdinalIgnoreCase);
            foreach (var h in result.Headers) colSums[h] = 0m;

            result.Rows = new List<Dictionary<string, object>>(dt.Rows.Count);
            result.RowsArray = new List<object?[]>(dt.Rows.Count);

            static decimal ToDec(object? val)
            {
                if (val == null || val == DBNull.Value) return 0m;
                if (val is decimal d) return d;
                if (decimal.TryParse(val.ToString(), out decimal num)) return num;
                return 0m;
            }

            foreach (DataRow row in dt.Rows)
            {
                var rowDict = new Dictionary<string, object>(result.Headers.Count, StringComparer.OrdinalIgnoreCase);

                string jobNo = row["JobNo"]?.ToString() ?? "";
                string customerName = row["CustomerName"]?.ToString() ?? "";
                decimal billAmount = ToDec(row["BillAmount"]);
                decimal hqExpense = ToDec(row["HQExpense"]);
                decimal cash = ToDec(row["BillReceivedByCash"]);
                string bankAcc = row["BillReceivedBankName"] != DBNull.Value ? row["BillReceivedBankName"]?.ToString() ?? "" : "";
                decimal bank = ToDec(row["BillReceivedByBank"]);
                string ffName = row["FreightForwarderName"] != DBNull.Value ? row["FreightForwarderName"]?.ToString() ?? "" : "";
                decimal adjFreight = ToDec(row["AdjsutmentAgainestFreightBill"]);

                rowDict["JobNo"] = jobNo;
                rowDict["CustomerName"] = customerName;
                rowDict["Revenue/ Total Bill"] = billAmount;
                colSums["Revenue/ Total Bill"] += billAmount;

                decimal ttlOprExps = 0m;
                foreach (var expCol in expenseCols)
                {
                    decimal amt = ToDec(row[expCol]);
                    if (amt != 0m)
                    {
                        rowDict[expCol] = amt;
                        ttlOprExps += amt;
                        colSums[expCol] += amt;
                    }
                    else
                    {
                        rowDict[expCol] = null!;
                    }
                }

                decimal gp = billAmount - ttlOprExps;
                decimal totalExps = ttlOprExps + hqExpense;
                decimal profit = gp - hqExpense;
                decimal totalReceived = cash + bank + adjFreight;
                decimal dues = billAmount - totalReceived;

                rowDict["TTL Opr. Exps"] = ttlOprExps;
                colSums["TTL Opr. Exps"] += ttlOprExps;

                rowDict["GP"] = gp;
                colSums["GP"] += gp;

                rowDict["H/O Common Exps"] = hqExpense;
                colSums["H/O Common Exps"] += hqExpense;

                rowDict["Total Exps"] = totalExps;
                colSums["Total Exps"] += totalExps;

                rowDict["Profit/ (Loss)"] = profit;
                colSums["Profit/ (Loss)"] += profit;

                rowDict["Bill Received by Cash"] = cash;
                colSums["Bill Received by Cash"] += cash;

                rowDict["Bank Acc."] = string.IsNullOrEmpty(bankAcc) ? null! : bankAcc;

                rowDict["Bill Received by Bank"] = bank;
                colSums["Bill Received by Bank"] += bank;

                rowDict["Name of Freight Forwarder"] = string.IsNullOrEmpty(ffName) ? null! : ffName;

                rowDict["Adjustment against Freight Bill"] = adjFreight;
                colSums["Adjustment against Freight Bill"] += adjFreight;

                rowDict["Total Received"] = totalReceived;
                colSums["Total Received"] += totalReceived;

                rowDict["Dues/Outstanding"] = dues;
                colSums["Dues/Outstanding"] += dues;

                totalRevenue += billAmount;
                totalExpense += totalExps;
                netProfit += profit;

                if (result.HeadOfficeExpensePerJob == 0m && hqExpense > 0m)
                {
                    result.HeadOfficeExpensePerJob = hqExpense;
                }

                var rowArr = new object?[result.Headers.Count];
                for (int i = 0; i < result.Headers.Count; i++)
                {
                    rowDict.TryGetValue(result.Headers[i], out var v);
                    rowArr[i] = v;
                }

                result.Rows.Add(rowDict);
                result.RowsArray.Add(rowArr);
            }

            result.Summary.TotalJobs = result.Rows.Count;
            result.Summary.TotalRevenue = totalRevenue;
            result.Summary.TotalExpense = totalExpense;
            result.Summary.NetProfit = netProfit;
            result.Summary.GpMargin = totalRevenue > 0 ? Math.Round(netProfit * 100m / totalRevenue, 2) : 0m;
            result.Summary.ColumnTotals = colSums;

            return result;
        }

        private static void RecalculateSummary(JobWiseReconcileReportResultVM result)
        {
            decimal totalRevenue = 0m;
            decimal totalExpense = 0m;
            decimal netProfit = 0m;
            var colSums = new Dictionary<string, decimal>(StringComparer.OrdinalIgnoreCase);
            foreach (var h in result.Headers) colSums[h] = 0m;

            foreach (var row in result.Rows)
            {
                if (row.TryGetValue("BillAmount", out var bAmtObj) && bAmtObj != null)
                {
                    decimal bDec = bAmtObj is decimal bd ? bd : (decimal.TryParse(bAmtObj.ToString(), out decimal bNum) ? bNum : 0m);
                    totalRevenue += bDec;
                    if (colSums.ContainsKey("BillAmount")) colSums["BillAmount"] += bDec;
                }

                if (row.TryGetValue("TotalExpense", out var tExpObj) && tExpObj != null)
                {
                    decimal tDec = tExpObj is decimal td ? td : (decimal.TryParse(tExpObj.ToString(), out decimal tNum) ? tNum : 0m);
                    totalExpense += tDec;
                    if (colSums.ContainsKey("TotalExpense")) colSums["TotalExpense"] += tDec;
                }

                if (row.TryGetValue("Profit", out var prfObj) && prfObj != null)
                {
                    decimal pDec = prfObj is decimal pd ? pd : (decimal.TryParse(prfObj.ToString(), out decimal pNum) ? pNum : 0m);
                    netProfit += pDec;
                    if (colSums.ContainsKey("Profit")) colSums["Profit"] += pDec;
                }

                foreach (var head in result.ExpenseHeadColumns)
                {
                    if (row.TryGetValue(head, out var v) && v != null)
                    {
                        decimal amt = v is decimal ad ? ad : (decimal.TryParse(v.ToString(), out decimal aNum) ? aNum : 0m);
                        if (colSums.ContainsKey(head)) colSums[head] += amt;
                    }
                }
            }

            result.Summary.TotalJobs = result.Rows.Count;
            result.Summary.TotalRevenue = totalRevenue;
            result.Summary.TotalExpense = totalExpense;
            result.Summary.NetProfit = netProfit;
            result.Summary.GpMargin = totalRevenue > 0 ? Math.Round(netProfit * 100m / totalRevenue, 2) : 0m;
            result.Summary.ColumnTotals = colSums;
        }

        private static async Task EnrichWithAdministrativeCostAsync(
            SqlConnection conn,
            JobWiseReconcileReportResultVM result,
            DateTime fromDate,
            DateTime toDate)
        {
            result.WithAdmistCost = true;
            if (result.Rows.Count == 0) return;

            // 1. Calculate Head Office Common Expense per job
            decimal headOfficeExpensePerJob = 0m;
            try
            {
                const string hoSql = @"
                    SELECT 
                        ISNULL((SELECT SUM(ISNULL(d.DebitAmount, 0))
                                FROM Acc_VoucherEntryDetails d WITH (NOLOCK)
                                JOIN Acc_VoucherEntry a WITH (NOLOCK) ON d.VoucherEntryCodeNo = a.VoucherEntryCodeNo
                                WHERE (d.AccCode LIKE '302%' OR d.AccCode LIKE '303%' OR d.AccCode LIKE '304%')
                                  AND CAST(a.VoucherDate AS DATE) >= CAST(@FromDate AS DATE)
                                  AND CAST(a.VoucherDate AS DATE) <= CAST(@ToDate AS DATE)), 0) AS TotalHOExpense,
                        ISNULL((SELECT COUNT(DISTINCT BillNo)
                                FROM CF_BillEntry WITH (NOLOCK)
                                WHERE CAST(BillDate AS DATE) >= CAST(@FromDate AS DATE)
                                  AND CAST(BillDate AS DATE) <= CAST(@ToDate AS DATE)), 0) AS TotalJobCount;";

                await using var hoCmd = new SqlCommand(hoSql, conn);
                hoCmd.Parameters.Add(new SqlParameter("@FromDate", SqlDbType.DateTime) { Value = fromDate });
                hoCmd.Parameters.Add(new SqlParameter("@ToDate", SqlDbType.DateTime) { Value = toDate });
                await using var hoReader = await hoCmd.ExecuteReaderAsync();
                if (await hoReader.ReadAsync())
                {
                    decimal totalHOExpense = hoReader.IsDBNull(0) ? 0m : hoReader.GetDecimal(0);
                    int totalJobCount = hoReader.IsDBNull(1) ? 0 : hoReader.GetInt32(1);
                    if (totalJobCount > 0)
                    {
                        headOfficeExpensePerJob = Math.Round(totalHOExpense / totalJobCount, 2);
                    }
                }
            }
            catch (Exception ex)
            {
                Console.WriteLine($"Error calculating HO Expense: {ex.Message}");
            }
            result.HeadOfficeExpensePerJob = headOfficeExpensePerJob;

            // 2. Query Payment and Documentation details for the loaded jobs
            var jobNos = result.Rows
                .Select(r => r.TryGetValue("JobNo", out var j) ? j?.ToString() : null)
                .Where(j => !string.IsNullOrEmpty(j))
                .Distinct()
                .ToList();

            var paymentLookup = new Dictionary<string, (decimal Cash, string BankName, decimal Bank, string FreightForwarder, decimal FreightAdj)>(StringComparer.OrdinalIgnoreCase);

            if (jobNos.Count > 0)
            {
                try
                {
                    const int batchSize = 500;
                    for (int i = 0; i < jobNos.Count; i += batchSize)
                    {
                        var batch = jobNos.Skip(i).Take(batchSize).ToList();
                        string jobList = string.Join(",", batch);

                        const string paySql = @"
                            SELECT 
                                b.JobNo,
                                MAX(doc.NameOfFreightForwarder) AS FreightForwarderName,
                                ISNULL(SUM(CASE WHEN pr.PaymentModeCode = '001' AND pr.PaymentTypeID = '01' THEN prd.Amount ELSE 0 END), 0) AS BillReceivedByCash,
                                ISNULL(SUM(CASE WHEN pr.PaymentModeCode IN ('002', '003') AND pr.PaymentTypeID = '01' THEN prd.Amount ELSE 0 END), 0) AS BillReceivedByBank,
                                MAX(CASE WHEN pr.PaymentModeCode IN ('002', '003') AND pr.PaymentTypeID = '01' 
                                         THEN CONCAT(cbc.AccountName, '-', cbc.AccountNO, '-', bk.BankName) ELSE NULL END) AS BillReceivedBankName,
                                ISNULL(SUM(CASE WHEN pr.PaymentTypeID = '02' THEN prd.Amount ELSE 0 END), 0) AS AdjsutmentAgainestFreightBill
                            FROM CF_BillEntry b WITH (NOLOCK)
                            INNER JOIN STRING_SPLIT(@JobList, ',') j ON b.JobNo = j.value
                            LEFT JOIN Sep_Documentation doc WITH (NOLOCK) ON b.JobNo = doc.JobNo
                            LEFT JOIN PaymentReceiveDetails prd WITH (NOLOCK) ON b.BillNo = prd.InvoiceNo
                            LEFT JOIN PaymentReceive pr WITH (NOLOCK) ON prd.PaymentReceiveID = pr.PaymentReceiveID
                            LEFT JOIN Core_BankAccountInformation cbc WITH (NOLOCK) ON pr.DepositedACNo = cbc.AccountNO
                            LEFT JOIN Sales_Def_BankInfo bk WITH (NOLOCK) ON cbc.BankID = bk.BankID
                            GROUP BY b.JobNo;";

                        await using var payCmd = new SqlCommand(paySql, conn);
                        payCmd.Parameters.Add(new SqlParameter("@JobList", SqlDbType.NVarChar, -1) { Value = jobList });
                        await using var payReader = await payCmd.ExecuteReaderAsync();
                        while (await payReader.ReadAsync())
                        {
                            string jNo = payReader.GetString(0);
                            string ff = payReader.IsDBNull(1) ? "" : payReader.GetString(1);
                            decimal cash = payReader.IsDBNull(2) ? 0m : payReader.GetDecimal(2);
                            decimal bank = payReader.IsDBNull(3) ? 0m : payReader.GetDecimal(3);
                            string bankName = payReader.IsDBNull(4) ? "" : payReader.GetString(4);
                            decimal adj = payReader.IsDBNull(5) ? 0m : payReader.GetDecimal(5);

                            paymentLookup[jNo] = (cash, bankName, bank, ff, adj);
                        }
                    }
                }
                catch (Exception ex)
                {
                    Console.WriteLine($"Error querying payment details for admin cost: {ex.Message}");
                }
            }

            // 3. Rebuild headers for Admin Cost statement
            var newHeaders = new List<string>
            {
                "JobNo",
                "CustomerName",
                "BillAmount"
            };
            foreach (var h in result.ExpenseHeadColumns)
            {
                newHeaders.Add(h);
            }
            newHeaders.Add("TTL Opr. Exps");
            newHeaders.Add("GP");
            newHeaders.Add("H/O Common Exps");
            newHeaders.Add("Total Exps");
            newHeaders.Add("Profit/ (Loss)");
            newHeaders.Add("Bill Received by Cash");
            newHeaders.Add("Bank Acc.");
            newHeaders.Add("Bill Received by Bank");
            newHeaders.Add("Name of Freight Forwarder");
            newHeaders.Add("Adjustment against Freight Bill");
            newHeaders.Add("Total Received");
            newHeaders.Add("Dues/Outstanding");

            result.Headers = newHeaders;

            var colSums = new Dictionary<string, decimal>(StringComparer.OrdinalIgnoreCase);
            foreach (var h in newHeaders) colSums[h] = 0m;

            decimal totalRevenue = 0m;
            decimal totalExpense = 0m;
            decimal netProfit = 0m;

            var newRows = new List<Dictionary<string, object>>(result.Rows.Count);
            var newRowsArray = new List<object?[]>(result.Rows.Count);

            foreach (var oldRow in result.Rows)
            {
                var rowDict = new Dictionary<string, object>(newHeaders.Count);
                var rowArr = new object?[newHeaders.Count];

                string jNo = oldRow.TryGetValue("JobNo", out var jObj) ? jObj?.ToString() ?? "" : "";
                string cust = oldRow.TryGetValue("CustomerName", out var cObj) ? cObj?.ToString() ?? "" : "";
                decimal bAmt = 0m;
                if (oldRow.TryGetValue("BillAmount", out var bObj) && bObj != null)
                {
                    if (bObj is decimal bDec) bAmt = bDec;
                    else decimal.TryParse(bObj.ToString(), out bAmt);
                }

                rowDict["JobNo"] = jNo;
                rowArr[0] = jNo;

                rowDict["CustomerName"] = cust;
                rowArr[1] = cust;

                rowDict["BillAmount"] = bAmt;
                rowArr[2] = bAmt;
                colSums["BillAmount"] += bAmt;
                totalRevenue += bAmt;

                decimal ttlOprExps = 0m;
                int colIdx = 3;
                foreach (var head in result.ExpenseHeadColumns)
                {
                    decimal amt = 0m;
                    if (oldRow.TryGetValue(head, out var hVal) && hVal != null)
                    {
                        if (hVal is decimal dVal) amt = dVal;
                        else decimal.TryParse(hVal.ToString(), out amt);
                    }

                    if (amt != 0m)
                    {
                        rowDict[head] = amt;
                        rowArr[colIdx] = amt;
                        colSums[head] += amt;
                        ttlOprExps += amt;
                    }
                    else
                    {
                        rowDict[head] = null!;
                        rowArr[colIdx] = null;
                    }
                    colIdx++;
                }

                // TTL Opr. Exps
                rowDict["TTL Opr. Exps"] = ttlOprExps;
                rowArr[colIdx++] = ttlOprExps;
                colSums["TTL Opr. Exps"] += ttlOprExps;

                // GP
                decimal gp = bAmt - ttlOprExps;
                rowDict["GP"] = gp;
                rowArr[colIdx++] = gp;
                colSums["GP"] += gp;

                // H/O Common Exps
                decimal hoExps = headOfficeExpensePerJob;
                rowDict["H/O Common Exps"] = hoExps;
                rowArr[colIdx++] = hoExps;
                colSums["H/O Common Exps"] += hoExps;

                // Total Exps
                decimal totalExps = ttlOprExps + hoExps;
                rowDict["Total Exps"] = totalExps;
                rowArr[colIdx++] = totalExps;
                colSums["Total Exps"] += totalExps;
                totalExpense += totalExps;

                // Profit/ (Loss)
                decimal profit = bAmt - totalExps;
                rowDict["Profit/ (Loss)"] = profit;
                rowArr[colIdx++] = profit;
                colSums["Profit/ (Loss)"] += profit;
                netProfit += profit;

                // Payment and documentation
                paymentLookup.TryGetValue(jNo, out var payInfo);
                decimal cash = payInfo.Cash;
                string bankAcc = payInfo.BankName ?? "";
                decimal bank = payInfo.Bank;
                string ff = payInfo.FreightForwarder ?? "";
                decimal adjFreight = payInfo.FreightAdj;
                decimal totalReceived = cash + bank + adjFreight;
                decimal dues = bAmt - totalReceived;

                rowDict["Bill Received by Cash"] = cash;
                rowArr[colIdx++] = cash;
                colSums["Bill Received by Cash"] += cash;

                rowDict["Bank Acc."] = bankAcc;
                rowArr[colIdx++] = bankAcc;

                rowDict["Bill Received by Bank"] = bank;
                rowArr[colIdx++] = bank;
                colSums["Bill Received by Bank"] += bank;

                rowDict["Name of Freight Forwarder"] = ff;
                rowArr[colIdx++] = ff;

                rowDict["Adjustment against Freight Bill"] = adjFreight;
                rowArr[colIdx++] = adjFreight;
                colSums["Adjustment against Freight Bill"] += adjFreight;

                rowDict["Total Received"] = totalReceived;
                rowArr[colIdx++] = totalReceived;
                colSums["Total Received"] += totalReceived;

                rowDict["Dues/Outstanding"] = dues;
                rowArr[colIdx++] = dues;
                colSums["Dues/Outstanding"] += dues;

                newRows.Add(rowDict);
                newRowsArray.Add(rowArr);
            }

            result.Rows = newRows;
            result.RowsArray = newRowsArray;
            result.Summary.TotalJobs = newRows.Count;
            result.Summary.TotalRevenue = totalRevenue;
            result.Summary.TotalExpense = totalExpense;
            result.Summary.NetProfit = netProfit;
            result.Summary.GpMargin = totalRevenue > 0 ? Math.Round(netProfit * 100m / totalRevenue, 2) : 0m;
            result.Summary.ColumnTotals = colSums;
        }
        #endregion

        #region Export Excel (.xls HTML & .xlsx ClosedXML)
        public async Task<(byte[] FileBytes, string ContentType, string FileName)> ExportExcelAsync(JobWiseReconcileStatementFilterVM filter)
        {
            filter ??= new JobWiseReconcileStatementFilterVM();
            var data = await GetReportDataAsync(filter);
            string timeStamp = DateTime.Now.ToString("yyyyMMdd_HHmmss");

            var fromDate = ParseDate(filter.FromDate) ?? DateTime.Today.AddMonths(-3);
            var toDate = ParseDate(filter.ToDate) ?? DateTime.Today;
            string periodStr = $"Period From:{fromDate:dd/MM/yyyy} To {toDate:dd/MM/yyyy}";

            bool isHtmlXls = string.Equals(filter.ExportFormat, "XLS", StringComparison.OrdinalIgnoreCase);

            if (isHtmlXls)
            {
                byte[] xlsBytes;
                if (_cache == null)
                {
                    xlsBytes = await Task.Run(() => GenerateHtmlExcel(data, periodStr));
                }
                else
                {
                    var key = "XLS|" + DataKey(filter);
                    var lazy = Microsoft.Extensions.Caching.Memory.CacheExtensions.GetOrCreate(_cache, key, entry =>
                    {
                        entry.AbsoluteExpirationRelativeToNow = FileCacheDuration;
                        return new Lazy<Task<byte[]>>(() => Task.Run(() => GenerateHtmlExcel(data, periodStr)),
                            System.Threading.LazyThreadSafetyMode.ExecutionAndPublication);
                    })!;
                    try { xlsBytes = await lazy.Value; }
                    catch { _cache.Remove(key); throw; }
                }

                return (xlsBytes, "application/vnd.ms-excel", $"JobWiseReconcileStatement_{timeStamp}.xls");
            }
            else
            {
                byte[] xlsxBytes;
                if (_cache == null)
                {
                    xlsxBytes = await Task.Run(() => GenerateClosedXmlExcel(data, periodStr));
                }
                else
                {
                    var key = "XLSX|" + DataKey(filter);
                    var lazy = Microsoft.Extensions.Caching.Memory.CacheExtensions.GetOrCreate(_cache, key, entry =>
                    {
                        entry.AbsoluteExpirationRelativeToNow = FileCacheDuration;
                        return new Lazy<Task<byte[]>>(() => Task.Run(() => GenerateClosedXmlExcel(data, periodStr)),
                            System.Threading.LazyThreadSafetyMode.ExecutionAndPublication);
                    })!;
                    try { xlsxBytes = await lazy.Value; }
                    catch { _cache.Remove(key); throw; }
                }

                return (xlsxBytes, "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", $"JobWiseReconcileStatement_{timeStamp}.xlsx");
            }
        }

        /// <summary>
        /// Called after the grid loads: pre-builds the Excel on a background core so the Export click is instant.
        /// </summary>
        public void WarmExcelInBackground(JobWiseReconcileStatementFilterVM filter)
        {
            if (_cache == null || filter == null) return;
            var copy = new JobWiseReconcileStatementFilterVM
            {
                ExpenseTypeId = filter.ExpenseTypeId,
                FromDate = filter.FromDate,
                ToDate = filter.ToDate,
                CustomerId = filter.CustomerId,
                JobNo = filter.JobNo,
                BranchCode = filter.BranchCode,
                WithAdmistCost = filter.WithAdmistCost,
                ExportFormat = filter.ExportFormat
            };
            _ = Task.Run(() => ExportExcelAsync(copy)).ContinueWith(t =>
                Console.WriteLine($"[JobWiseReconcileStatementService] background Excel build failed: {t.Exception?.GetBaseException().Message}"),
                TaskContinuationOptions.OnlyOnFaulted);
        }

        private static byte[] GenerateHtmlExcel(JobWiseReconcileReportResultVM data, string periodStr)
        {
            if (data.WithAdmistCost)
            {
                return GenerateHtmlExcelWithAdminCost(data, periodStr);
            }

            int totalCols = Math.Max(data.Headers.Count, 5);
            var sb = new StringBuilder();

            sb.Append("<style>.textmode { } </style>");
            sb.Append("<table style='border-collapse: collapse;display: block;width:100%;table-layout: auto !important;border: Thin solid rgb(236,236,236);' id='tableId' runat='server' class='List table table-bordered table-striped table-hover'>");

            // Title Rows
            sb.Append("<tr style='border: Thin solid rgb(236,236,236);'>");
            sb.Append($"<td colspan='{totalCols}' style='border: Thin solid rgb(236,236,236);text-align:center; font-weight:bold; font-size:17px'>FORMOSA LOGISTICS LTD (C&F)</td>");
            sb.Append("</tr>");

            sb.Append("<tr style='border: Thin solid rgb(236,236,236);'>");
            sb.Append($"<td colspan='{totalCols}' style='border: Thin solid rgb(236,236,236);text-align:center; font-weight:bold; font-size:16px'>JOB NUMBER WISE RECONCILE STATEMENT(Actual)</td>");
            sb.Append("</tr>");

            sb.Append("<tr style='border: Thin solid rgb(236,236,236);'>");
            sb.Append($"<td colspan='{totalCols}' style='border: Thin solid rgb(236,236,236);text-align:center; font-weight:bold; font-size:15px'>{periodStr}</td>");
            sb.Append("</tr>");

            // Header Row
            sb.Append("<tr style='border: Thin solid rgb(236,236,236);'>");
            foreach (var col in data.Headers)
            {
                string headerName = col;
                if (string.Equals(col, "BillAmount", StringComparison.OrdinalIgnoreCase))
                {
                    headerName = "Revenue/ Total Bill";
                }
                else if (string.Equals(col, "JobNo", StringComparison.OrdinalIgnoreCase))
                {
                    headerName = "Job No.";
                }
                else if (string.Equals(col, "CustomerName", StringComparison.OrdinalIgnoreCase))
                {
                    headerName = "Customer Name";
                }

                sb.Append($"<td style='border: Thin solid rgb(236,236,236);text-align:center;font-weight:bold; font-size:13px;vertical-align : middle;width:120px;'>{headerName}</td>");
            }
            sb.Append("</tr>");

            // Data Rows
            foreach (var row in data.Rows)
            {
                sb.Append("<tr style='border: Thin solid rgb(236,236,236);'>");
                foreach (var col in data.Headers)
                {
                    row.TryGetValue(col, out var val);
                    bool isJobOrCustomer = string.Equals(col, "JobNo", StringComparison.OrdinalIgnoreCase) ||
                                          string.Equals(col, "CustomerName", StringComparison.OrdinalIgnoreCase);

                    if (isJobOrCustomer)
                    {
                        sb.Append($"<td style='text-align:center; border: Thin solid rgb(236,236,236);font-size:13px'>{val ?? ""}</td>");
                    }
                    else
                    {
                        if (val != null && decimal.TryParse(val.ToString(), out decimal decVal) && decVal != 0)
                        {
                            sb.Append($"<td style='text-align:right;border: Thin solid rgb(236,236,236); font-size:12px;mso-number-format:\\#\\,\\#\\#0\\.00;'>{decVal:0.00}</td>");
                        }
                        else
                        {
                            sb.Append("<td style='text-align:right;border: Thin solid rgb(236,236,236); font-size:12px;mso-number-format:\\#\\,\\#\\#0\\.00;'></td>");
                        }
                    }
                }
                sb.Append("</tr>");
            }

            // Total Row
            if (data.Rows.Count > 0)
            {
                sb.Append("<tr style='border: Thin solid rgb(236,236,236);font-weight:bold;background-color:#f1f5f9;'>");
                for (int i = 0; i < data.Headers.Count; i++)
                {
                    var col = data.Headers[i];
                    if (i == 0)
                    {
                        sb.Append("<td style='text-align:center;border: Thin solid rgb(236,236,236);font-size:13px;font-weight:bold;'>TOTAL</td>");
                    }
                    else if (string.Equals(col, "CustomerName", StringComparison.OrdinalIgnoreCase))
                    {
                        sb.Append("<td style='border: Thin solid rgb(236,236,236);'></td>");
                    }
                    else
                    {
                        data.Summary.ColumnTotals.TryGetValue(col, out decimal totalVal);
                        sb.Append($"<td style='text-align:right;border: Thin solid rgb(236,236,236);font-size:12px;font-weight:bold;mso-number-format:\\#\\,\\#\\#0\\.00;'>{totalVal:0.00}</td>");
                    }
                }
                sb.Append("</tr>");
            }

            sb.Append("</table>");

            // Encode with UTF-8 preamble for proper Excel character display
            var preamble = Encoding.UTF8.GetPreamble();
            var contentBytes = Encoding.UTF8.GetBytes(sb.ToString());
            var result = new byte[preamble.Length + contentBytes.Length];
            Buffer.BlockCopy(preamble, 0, result, 0, preamble.Length);
            Buffer.BlockCopy(contentBytes, 0, result, preamble.Length, contentBytes.Length);
            return result;
        }

        private static byte[] GenerateHtmlExcelWithAdminCost(JobWiseReconcileReportResultVM data, string periodStr)
        {
            int expCount = data.ExpenseHeadColumns.Count;
            int totalCols = Math.Max(data.Headers.Count, 5);
            var sb = new StringBuilder();

            sb.Append("<style>.textmode { } </style>");
            sb.Append("<table style='border-collapse: collapse;display: block;width:100%;table-layout: auto !important;border: Thin solid rgb(236,236,236);' id='tableId' runat='server' class='List table table-bordered table-striped table-hover'>");

            // Title Rows
            sb.Append("<tr style='border: Thin solid rgb(236,236,236);'>");
            sb.Append($"<td colspan='{totalCols}' style='border: Thin solid rgb(236,236,236);text-align:center; font-weight:bold; font-size:17px'>FORMOSA LOGISTICS LTD (C&F)</td>");
            sb.Append("</tr>");

            sb.Append("<tr style='border: Thin solid rgb(236,236,236);'>");
            sb.Append($"<td colspan='{totalCols}' style='border: Thin solid rgb(236,236,236);text-align:center; font-weight:bold; font-size:16px'>JOB NUMBER WISE RECONCILE STATEMENT</td>");
            sb.Append("</tr>");

            sb.Append("<tr style='border: Thin solid rgb(236,236,236);'>");
            sb.Append($"<td colspan='{totalCols}' style='border: Thin solid rgb(236,236,236);text-align:center; font-weight:bold; font-size:15px'>{periodStr}</td>");
            sb.Append("</tr>");

            // Tier 1 Header Row
            sb.Append("<tr style='border: Thin solid rgb(236,236,236);'>");
            sb.Append("<td style='text-align:center;font-weight:bold; font-size:13px;vertical-align : middle;' rowspan='2'>Job No.</td>");
            sb.Append("<td style='text-align:center;font-weight:bold; font-size:13px;vertical-align : middle;' rowspan='2'>Customer Name</td>");
            sb.Append("<td style='text-align:center;font-weight:bold; font-size:13px;vertical-align : middle;' rowspan='2'>Revenue/ Total Bill</td>");
            sb.Append($"<td colspan='{expCount + 1}' style='text-align:center;font-weight:bold;border: Thin solid rgb(236,236,236); font-size:13px;vertical-align : middle;'>Job Expenditure</td>");
            sb.Append("<td style='text-align:center;font-weight:bold; font-size:13px;vertical-align:middle;' rowspan='2'>GP</td>");
            sb.Append("<td style='border: Thin solid rgb(236,236,236);text-align:center; font-weight:bold; font-size:13px;width:120px;vertical-align : middle;'>H/O Common Exps</td>");
            sb.Append("<td style='border: Thin solid rgb(236,236,236);text-align:center; font-weight:bold; font-size:13px;width:120px;vertical-align : middle;'>Total Exps</td>");
            sb.Append("<td style='text-align:center;font-weight:bold; font-size:13px;vertical-align:middle;' rowspan='2'>Profit/ (Loss)</td>");
            sb.Append("<td style='border: Thin solid rgb(236,236,236);text-align:center; font-weight:bold; font-size:13px;width:120px;vertical-align : middle;' rowspan='2'>Bill Received by Cash</td>");
            sb.Append("<td style='border: Thin solid rgb(236,236,236);text-align:center; font-weight:bold; font-size:13px;width:120px;vertical-align : middle;' rowspan='2'>Bank Acc.</td>");
            sb.Append("<td style='border: Thin solid rgb(236,236,236);text-align:center; font-weight:bold; font-size:13px;width:120px;vertical-align : middle;' rowspan='2'>Bill Received by Bank</td>");
            sb.Append("<td style='border: Thin solid rgb(236,236,236);text-align:center; font-weight:bold; font-size:13px;width:120px;vertical-align : middle;' rowspan='2'>Name of Freight Forwarder</td>");
            sb.Append("<td style='border: Thin solid rgb(236,236,236);text-align:center; font-weight:bold; font-size:13px;width:120px;vertical-align : middle;' rowspan='2'>Adjustment against Freight Bill</td>");
            sb.Append("<td style='border: Thin solid rgb(236,236,236);text-align:center; font-weight:bold; font-size:13px;width:120px;vertical-align : middle;' rowspan='2'>Total Received</td>");
            sb.Append("<td style='border: Thin solid rgb(236,236,236);text-align:center; font-weight:bold; font-size:13px;width:120px;vertical-align : middle;' rowspan='2'>Dues/Outstanding</td>");
            sb.Append("</tr>");

            // Tier 2 Subheader Row (under Job Expenditure)
            sb.Append("<tr style='border: Thin solid rgb(236,236,236);'>");
            foreach (var head in data.ExpenseHeadColumns)
            {
                sb.Append($"<td style='border: Thin solid rgb(236,236,236);text-align:center; font-weight:bold; font-size:13px;width:120px;vertical-align : middle;'>{head}</td>");
            }
            sb.Append("<td style='border: Thin solid rgb(236,236,236);text-align:center; font-weight:bold; font-size:13px;width:120px;vertical-align : middle;'>TTL Opr. Exps</td>");
            sb.Append("</tr>");

            // Data Rows
            foreach (var row in data.Rows)
            {
                sb.Append("<tr style='border: Thin solid rgb(236,236,236);'>");
                foreach (var col in data.Headers)
                {
                    row.TryGetValue(col, out var val);
                    bool isText = string.Equals(col, "JobNo", StringComparison.OrdinalIgnoreCase) ||
                                  string.Equals(col, "CustomerName", StringComparison.OrdinalIgnoreCase) ||
                                  string.Equals(col, "Bank Acc.", StringComparison.OrdinalIgnoreCase) ||
                                  string.Equals(col, "Name of Freight Forwarder", StringComparison.OrdinalIgnoreCase);

                    if (isText)
                    {
                        sb.Append($"<td style='text-align:center; border: Thin solid rgb(236,236,236);font-size:13px'>{val ?? ""}</td>");
                    }
                    else
                    {
                        if (val != null && decimal.TryParse(val.ToString(), out decimal decVal) && decVal != 0)
                        {
                            sb.Append($"<td style='text-align:right;border: Thin solid rgb(236,236,236); font-size:12px;mso-number-format:\\#\\,\\#\\#0\\.00;'>{decVal:0.00}</td>");
                        }
                        else
                        {
                            sb.Append("<td style='text-align:right;border: Thin solid rgb(236,236,236); font-size:12px;mso-number-format:\\#\\,\\#\\#0\\.00;'>0.00</td>");
                        }
                    }
                }
                sb.Append("</tr>");
            }

            // Total Row
            if (data.Rows.Count > 0)
            {
                sb.Append("<tr style='border: Thin solid rgb(236,236,236);font-weight:bold;background-color:#f1f5f9;'>");
                for (int i = 0; i < data.Headers.Count; i++)
                {
                    var col = data.Headers[i];
                    bool isText = string.Equals(col, "CustomerName", StringComparison.OrdinalIgnoreCase) ||
                                  string.Equals(col, "Bank Acc.", StringComparison.OrdinalIgnoreCase) ||
                                  string.Equals(col, "Name of Freight Forwarder", StringComparison.OrdinalIgnoreCase);

                    if (i == 0)
                    {
                        sb.Append("<td style='text-align:center;border: Thin solid rgb(236,236,236);font-size:13px;font-weight:bold;'>TOTAL</td>");
                    }
                    else if (isText)
                    {
                        sb.Append("<td style='border: Thin solid rgb(236,236,236);'></td>");
                    }
                    else
                    {
                        data.Summary.ColumnTotals.TryGetValue(col, out decimal totalVal);
                        sb.Append($"<td style='text-align:right;border: Thin solid rgb(236,236,236);font-size:12px;font-weight:bold;mso-number-format:\\#\\,\\#\\#0\\.00;'>{totalVal:0.00}</td>");
                    }
                }
                sb.Append("</tr>");
            }

            sb.Append("</table>");

            var preamble = Encoding.UTF8.GetPreamble();
            var contentBytes = Encoding.UTF8.GetBytes(sb.ToString());
            var resultBytes = new byte[preamble.Length + contentBytes.Length];
            Buffer.BlockCopy(preamble, 0, resultBytes, 0, preamble.Length);
            Buffer.BlockCopy(contentBytes, 0, resultBytes, preamble.Length, contentBytes.Length);
            return resultBytes;
        }

        private static byte[] GenerateClosedXmlExcel(JobWiseReconcileReportResultVM data, string periodStr)
        {
            if (data.WithAdmistCost)
            {
                return GenerateClosedXmlExcelWithAdminCost(data, periodStr);
            }

            using var workbook = new XLWorkbook();
            var ws = workbook.Worksheets.Add("Job Wise Reconcile");
            ws.ShowGridLines = true;

            int colCount = Math.Max(data.Headers.Count, 5);

            // Title Rows
            ws.Cell(1, 1).Value = "FORMOSA LOGISTICS LTD (C&F)";
            ws.Range(1, 1, 1, colCount).Merge().Style.Font.Bold = true;
            ws.Range(1, 1, 1, colCount).Style.Font.FontSize = 15;
            ws.Range(1, 1, 1, colCount).Style.Alignment.Horizontal = XLAlignmentHorizontalValues.Center;

            ws.Cell(2, 1).Value = "JOB NUMBER WISE RECONCILE STATEMENT(Actual)";
            ws.Range(2, 1, 2, colCount).Merge().Style.Font.Bold = true;
            ws.Range(2, 1, 2, colCount).Style.Font.FontSize = 13;
            ws.Range(2, 1, 2, colCount).Style.Alignment.Horizontal = XLAlignmentHorizontalValues.Center;

            ws.Cell(3, 1).Value = periodStr;
            ws.Range(3, 1, 3, colCount).Merge().Style.Font.Bold = true;
            ws.Range(3, 1, 3, colCount).Style.Font.FontSize = 11;
            ws.Range(3, 1, 3, colCount).Style.Alignment.Horizontal = XLAlignmentHorizontalValues.Center;

            // Header Row & Column-Level Styles (pre-configuring columns is 100x faster than per-cell formatting)
            int headerRowIdx = 4;
            var isTextCol = new bool[data.Headers.Count];
            for (int c = 0; c < data.Headers.Count; c++)
            {
                string headerName = data.Headers[c];
                bool isText = string.Equals(headerName, "JobNo", StringComparison.OrdinalIgnoreCase) ||
                              string.Equals(headerName, "CustomerName", StringComparison.OrdinalIgnoreCase);
                isTextCol[c] = isText;

                string displayHeader = headerName;
                if (string.Equals(headerName, "BillAmount", StringComparison.OrdinalIgnoreCase))
                    displayHeader = "Revenue/ Total Bill";
                else if (string.Equals(headerName, "JobNo", StringComparison.OrdinalIgnoreCase))
                    displayHeader = "Job No.";
                else if (string.Equals(headerName, "CustomerName", StringComparison.OrdinalIgnoreCase))
                    displayHeader = "Customer Name";
                else if (string.Equals(headerName, "TotalExpense", StringComparison.OrdinalIgnoreCase))
                    displayHeader = "Total Expense";
                else if (string.Equals(headerName, "Profit", StringComparison.OrdinalIgnoreCase))
                    displayHeader = "Gross Profit";

                var cell = ws.Cell(headerRowIdx, c + 1);
                cell.Value = displayHeader;
                cell.Style.Font.Bold = true;
                cell.Style.Font.FontSize = 11;
                cell.Style.Alignment.Horizontal = XLAlignmentHorizontalValues.Center;
                cell.Style.Alignment.Vertical = XLAlignmentVerticalValues.Center;
                cell.Style.Alignment.WrapText = true;
                cell.Style.Fill.BackgroundColor = XLColor.FromHtml("#F1F5F9");
                cell.Style.Border.OutsideBorder = XLBorderStyleValues.Thin;
                cell.Style.Border.OutsideBorderColor = XLColor.FromHtml("#D1D5DB");

                var col = ws.Column(c + 1);
                if (isText)
                {
                    col.Style.Alignment.Horizontal = string.Equals(headerName, "CustomerName", StringComparison.OrdinalIgnoreCase)
                        ? XLAlignmentHorizontalValues.Left
                        : XLAlignmentHorizontalValues.Center;
                    col.Width = string.Equals(headerName, "CustomerName", StringComparison.OrdinalIgnoreCase) ? 40 : 20;
                }
                else
                {
                    col.Style.NumberFormat.Format = "#,##0.00";
                    col.Style.Alignment.Horizontal = XLAlignmentHorizontalValues.Right;
                    col.Width = Math.Clamp(displayHeader.Length + 4, 14, 28);
                }
            }
            ws.Row(headerRowIdx).Height = 28;
            ws.Row(headerRowIdx).Style.Alignment.WrapText = true;
            ws.Row(headerRowIdx).Style.Alignment.Vertical = XLAlignmentVerticalValues.Center;
            ws.Row(headerRowIdx).Style.Alignment.Horizontal = XLAlignmentHorizontalValues.Center;

            // Data Rows (direct typed assignment)
            int currentRow = 5;
            int colTotal = data.Headers.Count;
            foreach (var row in data.Rows)
            {
                for (int c = 0; c < colTotal; c++)
                {
                    if (row.TryGetValue(data.Headers[c], out var val) && val != null)
                    {
                        if (isTextCol[c])
                        {
                            ws.Cell(currentRow, c + 1).Value = val.ToString() ?? "";
                        }
                        else if (val is decimal decVal)
                        {
                            if (decVal != 0) ws.Cell(currentRow, c + 1).Value = decVal;
                        }
                        else if (decimal.TryParse(val.ToString(), out decimal parsedVal) && parsedVal != 0)
                        {
                            ws.Cell(currentRow, c + 1).Value = parsedVal;
                        }
                    }
                }
                currentRow++;
            }

            // Total Row
            if (data.Rows.Count > 0)
            {
                for (int c = 0; c < data.Headers.Count; c++)
                {
                    var col = data.Headers[c];
                    var cell = ws.Cell(currentRow, c + 1);

                    if (c == 0)
                    {
                        cell.Value = "TOTAL";
                        cell.Style.Alignment.Horizontal = XLAlignmentHorizontalValues.Center;
                    }
                    else if (isTextCol[c])
                    {
                        cell.Value = "";
                    }
                    else
                    {
                        data.Summary.ColumnTotals.TryGetValue(col, out decimal totalVal);
                        cell.Value = totalVal;
                    }

                    cell.Style.Font.Bold = true;
                    cell.Style.Font.FontSize = 10;
                    cell.Style.Fill.BackgroundColor = XLColor.FromHtml("#F8FAFC");
                    cell.Style.Border.TopBorder = XLBorderStyleValues.Thin;
                    cell.Style.Border.BottomBorder = XLBorderStyleValues.Double;
                    cell.Style.Border.TopBorderColor = XLColor.FromHtml("#CBD5E1");
                    cell.Style.Border.BottomBorderColor = XLColor.FromHtml("#CBD5E1");
                }
            }

            // Ensure Column A (Job No.) and Column B (Customer Name) take as much space as needed by their data
            ws.Column(1).AdjustToContents(headerRowIdx, currentRow);
            ws.Column(2).AdjustToContents(headerRowIdx, currentRow);
            if (ws.Column(1).Width < 22) ws.Column(1).Width = 22;
            if (ws.Column(2).Width < 38) ws.Column(2).Width = 38;

            using var ms = new MemoryStream();
            workbook.SaveAs(ms);
            return ms.ToArray();
        }

        private static byte[] GenerateClosedXmlExcelWithAdminCost(JobWiseReconcileReportResultVM data, string periodStr)
        {
            using var workbook = new XLWorkbook();
            var ws = workbook.Worksheets.Add("Job Wise Reconcile");
            ws.ShowGridLines = true;

            int expCount = data.ExpenseHeadColumns.Count;
            int totalCols = data.Headers.Count;

            // Title Rows
            ws.Cell(1, 1).Value = "FORMOSA LOGISTICS LTD (C&F)";
            ws.Range(1, 1, 1, totalCols).Merge().Style.Font.Bold = true;
            ws.Range(1, 1, 1, totalCols).Style.Font.FontSize = 15;
            ws.Range(1, 1, 1, totalCols).Style.Alignment.Horizontal = XLAlignmentHorizontalValues.Center;

            ws.Cell(2, 1).Value = "JOB NUMBER WISE RECONCILE STATEMENT";
            ws.Range(2, 1, 2, totalCols).Merge().Style.Font.Bold = true;
            ws.Range(2, 1, 2, totalCols).Style.Font.FontSize = 13;
            ws.Range(2, 1, 2, totalCols).Style.Alignment.Horizontal = XLAlignmentHorizontalValues.Center;

            ws.Cell(3, 1).Value = periodStr;
            ws.Range(3, 1, 3, totalCols).Merge().Style.Font.Bold = true;
            ws.Range(3, 1, 3, totalCols).Style.Font.FontSize = 11;
            ws.Range(3, 1, 3, totalCols).Style.Alignment.Horizontal = XLAlignmentHorizontalValues.Center;

            // Row 4 & 5: 2-Tier Merged Headers
            // Col 1: Job No.
            ws.Range(4, 1, 5, 1).Merge().Value = "Job No.";
            // Col 2: Customer Name
            ws.Range(4, 2, 5, 2).Merge().Value = "Customer Name";
            // Col 3: Revenue/ Total Bill
            ws.Range(4, 3, 5, 3).Merge().Value = "Revenue/ Total Bill";

            // Job Expenditure (merged over dynamic expense heads + TTL Opr. Exps)
            int expStartCol = 4;
            int expEndCol = 3 + expCount + 1;
            ws.Range(4, expStartCol, 4, expEndCol).Merge().Value = "Job Expenditure";
            for (int i = 0; i < expCount; i++)
            {
                ws.Cell(5, expStartCol + i).Value = data.ExpenseHeadColumns[i];
            }
            ws.Cell(5, expEndCol).Value = "TTL Opr. Exps";

            // Remaining columns
            int c = expEndCol + 1;
            ws.Range(4, c, 5, c).Merge().Value = "GP"; c++;
            ws.Range(4, c, 5, c).Merge().Value = "H/O Common Exps"; c++;
            ws.Range(4, c, 5, c).Merge().Value = "Total Exps"; c++;
            ws.Range(4, c, 5, c).Merge().Value = "Profit/ (Loss)"; c++;
            ws.Range(4, c, 5, c).Merge().Value = "Bill Received by Cash"; c++;
            ws.Range(4, c, 5, c).Merge().Value = "Bank Acc."; c++;
            ws.Range(4, c, 5, c).Merge().Value = "Bill Received by Bank"; c++;
            ws.Range(4, c, 5, c).Merge().Value = "Name of Freight Forwarder"; c++;
            ws.Range(4, c, 5, c).Merge().Value = "Adjustment against Freight Bill"; c++;
            ws.Range(4, c, 5, c).Merge().Value = "Total Received"; c++;
            ws.Range(4, c, 5, c).Merge().Value = "Dues/Outstanding";

            // Style headers
            var headerRange = ws.Range(4, 1, 5, totalCols);
            headerRange.Style.Font.Bold = true;
            headerRange.Style.Font.FontSize = 10;
            headerRange.Style.Alignment.Horizontal = XLAlignmentHorizontalValues.Center;
            headerRange.Style.Alignment.Vertical = XLAlignmentVerticalValues.Center;
            headerRange.Style.Alignment.WrapText = true;
            headerRange.Style.Fill.BackgroundColor = XLColor.FromHtml("#F1F5F9");
            headerRange.Style.Border.InsideBorder = XLBorderStyleValues.Thin;
            headerRange.Style.Border.OutsideBorder = XLBorderStyleValues.Thin;
            headerRange.Style.Border.InsideBorderColor = XLColor.FromHtml("#D1D5DB");
            headerRange.Style.Border.OutsideBorderColor = XLColor.FromHtml("#D1D5DB");
            ws.Row(4).Height = 28;
            ws.Row(5).Height = 58;

            // Ensure every individual cell in header rows 4 & 5 is middle-aligned and centered
            for (int r = 4; r <= 5; r++)
            {
                ws.Row(r).Style.Alignment.WrapText = true;
                ws.Row(r).Style.Alignment.Vertical = XLAlignmentVerticalValues.Center;
                ws.Row(r).Style.Alignment.Horizontal = XLAlignmentHorizontalValues.Center;

                for (int colIdx = 1; colIdx <= totalCols; colIdx++)
                {
                    var cell = ws.Cell(r, colIdx);
                    cell.Style.Alignment.Horizontal = XLAlignmentHorizontalValues.Center;
                    cell.Style.Alignment.Vertical = XLAlignmentVerticalValues.Center;
                    cell.Style.Alignment.WrapText = true;
                }
            }

            // Column widths and formats
            var isTextCol = new bool[totalCols];
            for (int ci = 0; ci < totalCols; ci++)
            {
                string h = data.Headers[ci];
                bool isText = string.Equals(h, "JobNo", StringComparison.OrdinalIgnoreCase) ||
                              string.Equals(h, "CustomerName", StringComparison.OrdinalIgnoreCase) ||
                              string.Equals(h, "Bank Acc.", StringComparison.OrdinalIgnoreCase) ||
                              string.Equals(h, "Name of Freight Forwarder", StringComparison.OrdinalIgnoreCase);
                isTextCol[ci] = isText;
                var col = ws.Column(ci + 1);
                if (isText)
                {
                    col.Style.Alignment.Horizontal = string.Equals(h, "CustomerName", StringComparison.OrdinalIgnoreCase)
                        ? XLAlignmentHorizontalValues.Left
                        : XLAlignmentHorizontalValues.Center;
                    col.Width = string.Equals(h, "CustomerName", StringComparison.OrdinalIgnoreCase) ? 35 : 20;
                }
                else
                {
                    col.Style.NumberFormat.Format = "#,##0.00";
                    col.Style.Alignment.Horizontal = XLAlignmentHorizontalValues.Right;
                    col.Width = 16;
                }
            }

            // Data rows starting row 6
            int curRow = 6;
            foreach (var row in data.Rows)
            {
                for (int ci = 0; ci < totalCols; ci++)
                {
                    if (row.TryGetValue(data.Headers[ci], out var val) && val != null)
                    {
                        if (isTextCol[ci])
                        {
                            ws.Cell(curRow, ci + 1).Value = val.ToString() ?? "";
                        }
                        else if (val is decimal decVal)
                        {
                            if (decVal != 0) ws.Cell(curRow, ci + 1).Value = decVal;
                        }
                        else if (decimal.TryParse(val.ToString(), out decimal parsedVal) && parsedVal != 0)
                        {
                            ws.Cell(curRow, ci + 1).Value = parsedVal;
                        }
                    }
                }
                curRow++;
            }

            // Total row
            if (data.Rows.Count > 0)
            {
                for (int ci = 0; ci < totalCols; ci++)
                {
                    var colName = data.Headers[ci];
                    var cell = ws.Cell(curRow, ci + 1);
                    if (ci == 0)
                    {
                        cell.Value = "TOTAL";
                        cell.Style.Alignment.Horizontal = XLAlignmentHorizontalValues.Center;
                    }
                    else if (isTextCol[ci])
                    {
                        cell.Value = "";
                    }
                    else
                    {
                        data.Summary.ColumnTotals.TryGetValue(colName, out decimal tot);
                        cell.Value = tot;
                    }

                    cell.Style.Font.Bold = true;
                    cell.Style.Fill.BackgroundColor = XLColor.FromHtml("#F8FAFC");
                    cell.Style.Border.TopBorder = XLBorderStyleValues.Thin;
                    cell.Style.Border.BottomBorder = XLBorderStyleValues.Double;
                    cell.Style.Border.TopBorderColor = XLColor.FromHtml("#CBD5E1");
                    cell.Style.Border.BottomBorderColor = XLColor.FromHtml("#CBD5E1");
                }
            }

            // Ensure Column A (Job No.) and Column B (Customer Name) take as much space as needed by their data
            ws.Column(1).AdjustToContents(4, curRow);
            ws.Column(2).AdjustToContents(4, curRow);
            if (ws.Column(1).Width < 22) ws.Column(1).Width = 22;
            if (ws.Column(2).Width < 38) ws.Column(2).Width = 38;

            using var ms = new MemoryStream();
            workbook.SaveAs(ms);
            return ms.ToArray();
        }

        private static DateTime? ParseDate(string? input)
        {
            if (string.IsNullOrWhiteSpace(input)) return null;

            var formats = new[] { "dd/MM/yyyy", "d/M/yyyy", "yyyy-MM-dd", "dd-MM-yyyy", "MM/dd/yyyy" };
            if (DateTime.TryParseExact(input.Trim(), formats, CultureInfo.InvariantCulture, DateTimeStyles.None, out var dt))
            {
                return dt;
            }
            if (DateTime.TryParse(input.Trim(), out dt))
            {
                return dt;
            }
            return null;
        }
        #endregion
    }
}
