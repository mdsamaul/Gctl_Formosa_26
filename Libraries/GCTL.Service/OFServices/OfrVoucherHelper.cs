using Dapper;
using GCTL.Data.Models;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Storage;
using System;
using System.Collections.Generic;
using System.Data;
using System.Linq;
using System.Threading.Tasks;

namespace GCTL.Service.OFServices
{
    internal static class OfrVoucherHelper
    {
        private sealed class VoucherBalanceRow
        {
            public decimal TotalDebit { get; set; }
            public decimal TotalCredit { get; set; }
            public int LineCount { get; set; }
        }

        public static bool ValidatePreSpForApproval(IEnumerable<CfOperationalFundRequisitionDetail> details)
        {
            var list = details?.ToList() ?? new List<CfOperationalFundRequisitionDetail>();
            if (list.Count == 0) return false;

            decimal totalDebit = 0m;
            decimal totalCredit = 0m;

            foreach (var d in list)
            {
                decimal amount = Math.Round(d.ActualAmount ?? 0m, 2);
                if (amount <= 0m) continue;

                totalDebit += amount;

                var cb = d.DetailsCashBank?.Trim();
                if (string.Equals(cb, "Cash", StringComparison.OrdinalIgnoreCase) ||
                    string.Equals(cb, "Bank", StringComparison.OrdinalIgnoreCase) ||
                    string.Equals(cb, "Employee", StringComparison.OrdinalIgnoreCase))
                {
                    totalCredit += amount;
                }
            }

            return totalDebit > 0m && totalDebit == totalCredit;
        }

        public static bool ValidatePreSpForAdjust(IEnumerable<CfOperationalFundRequisitionDetail> details)
        {
            var list = details?.ToList() ?? new List<CfOperationalFundRequisitionDetail>();
            if (list.Count == 0) return false;

            decimal totalAdjust = 0m;
            foreach (var d in list)
            {
                decimal actual = Math.Round(d.ActualAmount ?? 0m, 2);
                decimal adjust = Math.Round(d.AdjustApprovalAmount ?? 0m, 2);
                totalAdjust += adjust;

                if (adjust > actual && string.IsNullOrWhiteSpace(d.AdjustDetailsCashBank))
                {
                    return false;
                }
            }

            return totalAdjust > 0m;
        }

        public static async Task<bool> ExecuteAndValidateVoucherAsync(
            GCTL_ERP_DBContext? dbContext,
            IDbConnection? fallbackConnection,
            string spName,
            string jobNo,
            string periodCodeNo)
        {
            var conn = dbContext?.Database.GetDbConnection() ?? fallbackConnection;
            if (conn == null || string.IsNullOrWhiteSpace(jobNo))
                return false;

            var dbTx = dbContext?.Database.CurrentTransaction?.GetDbTransaction();

            if (conn.State != ConnectionState.Open)
            {
                if (conn is System.Data.Common.DbConnection dbConn)
                    await dbConn.OpenAsync();
                else
                    conn.Open();
            }

            await conn.ExecuteAsync(
                spName,
                new { JobNo = jobNo },
                transaction: dbTx,
                commandType: CommandType.StoredProcedure,
                commandTimeout: 120);

            const string sql = @"
                SELECT ISNULL(SUM(CAST(d.DebitAmount AS decimal(18,2))), 0) AS TotalDebit,
                       ISNULL(SUM(CAST(d.CreditAmount AS decimal(18,2))), 0) AS TotalCredit,
                       COUNT(*) AS LineCount
                FROM dbo.Acc_VoucherEntry v
                JOIN dbo.Acc_VoucherEntryDetails d ON v.VoucherEntryCodeNo = d.VoucherEntryCodeNo
                WHERE v.InvoiceNo = @JobNo AND v.PeriodCodeNo = @PeriodCodeNo";

            var totals = await conn.QueryFirstOrDefaultAsync<VoucherBalanceRow>(
                sql,
                new { JobNo = jobNo, PeriodCodeNo = periodCodeNo },
                transaction: dbTx);

            return totals != null &&
                   totals.LineCount >= 2 &&
                   totals.TotalDebit > 0m &&
                   totals.TotalDebit == totals.TotalCredit;
        }
    }
}
