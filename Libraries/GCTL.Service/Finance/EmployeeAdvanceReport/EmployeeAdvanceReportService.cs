using System;
using System.Collections.Generic;
using System.Data;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using ClosedXML.Excel;
using Dapper;
using GCTL.Core.ViewModels;
using GCTL.Core.ViewModels.Finance.EmployeeAdvanceReport;
using GCTL.Data.Models;
using Microsoft.Data.SqlClient;
using Microsoft.EntityFrameworkCore;
using QuestPDF.Fluent;
using QuestPDF.Helpers;
using QuestPDF.Infrastructure;

namespace GCTL.Service.Finance.EmployeeAdvanceReport
{
    public class EmployeeAdvanceReportService : IEmployeeAdvanceReportService
    {
        private readonly GCTL_ERP_DBContext _context;

        public EmployeeAdvanceReportService(GCTL_ERP_DBContext context)
        {
            _context = context;
        }

        public async Task<List<CommonSelectVM>> GetCompaniesAsync()
        {
            try
            {
                return await _context.CoreCompanies
                    .AsNoTracking()
                    .OrderBy(o => o.CompanyName)
                    .Select(o => new CommonSelectVM
                    {
                        Id = 1,
                        Code = o.CompanyCode,
                        Name = o.CompanyName
                    })
                    .ToListAsync();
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
                var query = _context.CoreBranches.AsNoTracking().AsQueryable();
                if (!string.IsNullOrWhiteSpace(companyCode) && companyCode != "0" && !string.Equals(companyCode, "All", StringComparison.OrdinalIgnoreCase))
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
                    })
                    .ToListAsync();
            }
            catch
            {
                return new List<CommonSelectVM>();
            }
        }

        public async Task<List<CommonSelectVM>> GetEmployeeAdvanceAccountsAsync()
        {
            try
            {
                return await _context.AccGeneralLedgers
                    .AsNoTracking()
                    .Where(x => x.SubsidiaryLedgerCodeNo == "10200300004"
                             && (x.IsActive == null || x.IsActive == "1" || x.IsActive == "Y" || x.IsActive == "y"))
                    .OrderBy(x => x.GeneralLedgerCodeNo)
                    .Select(x => new CommonSelectVM
                    {
                        Code = x.GeneralLedgerCodeNo,
                        Name = $"{x.GeneralLedgerName} ({x.GeneralLedgerCodeNo})"
                    })
                    .ToListAsync();
            }
            catch
            {
                return new List<CommonSelectVM>();
            }
        }

        public async Task<EmployeeAdvanceReportResponseVM> GetReportAsync(EmployeeAdvanceReportFilterVM filter)
        {
            filter ??= new EmployeeAdvanceReportFilterVM();
            int pageNumber = filter.PageNumber < 1 ? 1 : filter.PageNumber;
            int pageSize = filter.PageSize;

            return await ExecuteSpAsync(filter, pageNumber, pageSize);
        }

        private async Task<EmployeeAdvanceReportResponseVM> ExecuteSpAsync(
            EmployeeAdvanceReportFilterVM filter,
            int pageNumber,
            int pageSize)
        {
            var connStr = _context.Database.GetConnectionString()
                ?? throw new InvalidOperationException("Database connection string is not configured.");

            await using var conn = new SqlConnection(connStr);
            await conn.OpenAsync();

            var parameters = new DynamicParameters();
            parameters.Add("@CompanyCode", string.IsNullOrWhiteSpace(filter.CompanyCode) ? "All" : filter.CompanyCode);
            parameters.Add("@BranchCode", string.IsNullOrWhiteSpace(filter.BranchCode) ? "All" : filter.BranchCode);
            parameters.Add("@EmployeeAccCode", string.IsNullOrWhiteSpace(filter.EmployeeAccCode) ? "All" : filter.EmployeeAccCode);
            parameters.Add("@FromDate", filter.FromDate?.Date);
            parameters.Add("@ToDate", filter.ToDate?.Date);
            parameters.Add("@TxType", string.IsNullOrWhiteSpace(filter.TxType) ? "All" : filter.TxType);
            parameters.Add("@SearchText", string.IsNullOrWhiteSpace(filter.SearchText) ? null : filter.SearchText.Trim());
            parameters.Add("@PageNumber", pageNumber);
            parameters.Add("@PageSize", pageSize);

            using var multi = await conn.QueryMultipleAsync(
                "dbo.Rpt_proc_EmployeeAdvanceReport",
                parameters,
                commandType: CommandType.StoredProcedure,
                commandTimeout: 120);

            var summary = await multi.ReadFirstOrDefaultAsync<EmployeeAdvanceSummaryVM>()
                ?? new EmployeeAdvanceSummaryVM();
            var rows = (await multi.ReadAsync<EmployeeAdvanceRowVM>()).ToList();

            return new EmployeeAdvanceReportResponseVM
            {
                Summary = summary,
                Rows = rows,
                PageNumber = pageNumber,
                PageSize = pageSize > 0 ? pageSize : Math.Max(rows.Count, 1),
                TotalRows = summary.TotalRows
            };
        }

        public async Task<EmployeeAdvanceVoucherModalVM?> GetVoucherDetailsAsync(string voucherNo)
        {
            if (string.IsNullOrWhiteSpace(voucherNo))
                return null;

            var connStr = _context.Database.GetConnectionString()
                ?? throw new InvalidOperationException("Database connection string is not configured.");

            await using var conn = new SqlConnection(connStr);
            await conn.OpenAsync();

            const string sql = @"
                SELECT TOP 1
                    v.VoucherNo,
                    v.VoucherDate,
                    v.InvoiceNo,
                    v.Narration,
                    COALESCE(NULLIF(LTRIM(RTRIM(v.LUser)), ''), ofr.OfrCreatedBy) AS CreatedBy,
                    COALESCE(ofr.OfrApprovedBy, ofr.OfrAdjustBy) AS ApprovedBy,
                    v.LDate AS CreatedDate,
                    CASE
                        WHEN NULLIF(LTRIM(RTRIM(v.LUser)), '') IS NOT NULL THEN N'Voucher Entry'
                        WHEN ofr.OFRNo IS NOT NULL THEN N'OFR Auto (' + ofr.OFRNo + N')'
                        ELSE N'System / Auto'
                    END AS SourceInfo
                FROM dbo.Acc_VoucherEntry v WITH (NOLOCK)
                OUTER APPLY (
                    SELECT TOP 1
                        NULLIF(LTRIM(RTRIM(e.LUser)), '') AS OfrCreatedBy,
                        NULLIF(LTRIM(RTRIM(e.ApprovedUser)), '') AS OfrApprovedBy,
                        NULLIF(LTRIM(RTRIM(e.BillAdjustApprovalUser)), '') AS OfrAdjustBy,
                        e.OFRNo
                    FROM dbo.CF_OperationalFundRequisitionEntry e WITH (NOLOCK)
                    WHERE v.InvoiceNo IS NOT NULL AND e.JobNo = v.InvoiceNo
                    ORDER BY e.TC DESC
                ) ofr
                WHERE v.VoucherNo = @VoucherNo;

                SELECT
                    vd.AccCode,
                    ISNULL(g.GeneralLedgerName, vd.AccCode) AS AccountName,
                    vd.Description,
                    CAST(ISNULL(vd.DebitAmount, 0) AS DECIMAL(18,2)) AS DebitAmount,
                    CAST(ISNULL(vd.CreditAmount, 0) AS DECIMAL(18,2)) AS CreditAmount
                FROM dbo.Acc_VoucherEntry v WITH (NOLOCK)
                INNER JOIN dbo.Acc_VoucherEntryDetails vd WITH (NOLOCK)
                    ON v.VoucherEntryCodeNo = vd.VoucherEntryCodeNo
                LEFT JOIN dbo.Acc_GeneralLedger g WITH (NOLOCK)
                    ON vd.AccCode = g.GeneralLedgerCodeNo
                WHERE v.VoucherNo = @VoucherNo
                ORDER BY vd.autoId ASC;";

            using var multi = await conn.QueryMultipleAsync(sql, new { VoucherNo = voucherNo.Trim() });
            var header = await multi.ReadFirstOrDefaultAsync<EmployeeAdvanceVoucherModalVM>();
            if (header == null)
                return null;

            header.Lines = (await multi.ReadAsync<EmployeeAdvanceVoucherLineVM>()).ToList();
            return header;
        }

        public async Task<EmployeeAdvanceOfrModalVM?> GetOfrDetailsAsync(string ofrNo)
        {
            if (string.IsNullOrWhiteSpace(ofrNo))
                return null;

            var connStr = _context.Database.GetConnectionString()
                ?? throw new InvalidOperationException("Database connection string is not configured.");

            await using var conn = new SqlConnection(connStr);
            await conn.OpenAsync();

            const string sql = @"
                SELECT TOP 1
                    e.OFRNo AS OfrNo,
                    e.OFRDate AS OfrDate,
                    e.ApprovedDate AS ApprovedDate,
                    e.JobNo AS JobNo,
                    c.CustomerName AS CustomerName,
                    et.ExpenseType AS ShipmentMode,
                    e.ApprovedUser AS ApprovedUser
                FROM dbo.CF_OperationalFundRequisitionEntry e WITH (NOLOCK)
                LEFT JOIN dbo.Sep_Documentation doc WITH (NOLOCK) ON e.JobNo = doc.JobNo
                LEFT JOIN dbo.Sales_Customer c WITH (NOLOCK) ON doc.CustomerID = c.CustomerID
                LEFT JOIN dbo.CF_Def_ExpenseType et WITH (NOLOCK) ON e.ExpenseTypeID = et.ExpenseTypeID
                WHERE e.OFRNo = @OfrNo;

                SELECT
                    ISNULL(h.ExpenseHead, d.ExpenseHeadID) AS ExpenseHead,
                    st.ServiceTypeName AS ServiceType,
                    COALESCE(NULLIF(LTRIM(RTRIM(d.AdjustDetailsCashBank)), ''), d.DetailsCashBank, 'Cash') AS PaymentMode,
                    CASE
                        WHEN g.GeneralLedgerName IS NOT NULL
                            THEN g.GeneralLedgerName + ' (' + g.GeneralLedgerCodeNo + ')'
                        WHEN b.AccountName IS NOT NULL
                            THEN b.AccountName + ' (' + b.AccountNo + ')'
                        ELSE COALESCE(NULLIF(LTRIM(RTRIM(d.AdjustDetailsBankAccount)), ''), d.DetailsBankAccount)
                    END AS AccountName,
                    CAST(ISNULL(d.EstimatedAmount, 0) AS DECIMAL(18,2)) AS EstimatedAmount,
                    CAST(ISNULL(d.ActualAmount, 0) AS DECIMAL(18,2)) AS ActualAmount,
                    CAST(ISNULL(d.AdjustApprovalAmount, 0) AS DECIMAL(18,2)) AS AdjustApprovalAmount,
                    d.ExpenseHeadRemarks AS Remarks
                FROM dbo.CF_OperationalFundRequisitionDetails d WITH (NOLOCK)
                LEFT JOIN dbo.CF_Def_ExpenseHead h WITH (NOLOCK) ON d.ExpenseHeadID = h.ExpenseHeadID
                LEFT JOIN dbo.Core_ServiceType st WITH (NOLOCK) ON d.ServiceTypeID = st.ServiceTypeID
                LEFT JOIN dbo.Acc_GeneralLedger g WITH (NOLOCK)
                    ON g.GeneralLedgerCodeNo = COALESCE(NULLIF(LTRIM(RTRIM(d.AdjustDetailsBankAccount)), ''), d.DetailsBankAccount)
                OUTER APPLY (
                    SELECT TOP 1 ba.AccountNo, ba.AccountName
                    FROM dbo.Core_BankAccountInformation ba WITH (NOLOCK)
                    WHERE ba.AccountNo = COALESCE(NULLIF(LTRIM(RTRIM(d.AdjustDetailsBankAccount)), ''), d.DetailsBankAccount)
                ) b
                WHERE d.OFRNo = @OfrNo
                ORDER BY d.TC ASC;";

            using var multi = await conn.QueryMultipleAsync(sql, new { OfrNo = ofrNo.Trim() });
            var header = await multi.ReadFirstOrDefaultAsync<EmployeeAdvanceOfrModalVM>();
            if (header == null)
                return null;

            header.Lines = (await multi.ReadAsync<EmployeeAdvanceOfrLineVM>()).ToList();
            return header;
        }

        public async Task<byte[]> ExportExcelAsync(EmployeeAdvanceReportFilterVM filter)
        {
            filter ??= new EmployeeAdvanceReportFilterVM();
            var data = await ExecuteSpAsync(filter, 1, 0);
            var s = data.Summary;

            using var wb = new XLWorkbook();
            var ws = wb.Worksheets.Add("Employee Advance Report");

            // Title & Meta
            ws.Cell(1, 1).Value = s.CompanyName;
            ws.Range(1, 1, 1, 11).Merge().Style
                .Font.SetBold(true).Font.SetFontSize(14)
                .Alignment.SetHorizontal(XLAlignmentHorizontalValues.Center);

            ws.Cell(2, 1).Value = "Employee Advance & Job-Wise Expense Report";
            ws.Range(2, 1, 2, 11).Merge().Style
                .Font.SetBold(true).Font.SetFontSize(11)
                .Alignment.SetHorizontal(XLAlignmentHorizontalValues.Center);

            ws.Cell(3, 1).Value = $"Employee: {s.EmployeeName}   |   Branch: {s.BranchName}   |   Period: {s.FromDate:dd/MM/yyyy} - {s.ToDate:dd/MM/yyyy}";
            ws.Range(3, 1, 3, 11).Merge().Style
                .Font.SetFontSize(10)
                .Alignment.SetHorizontal(XLAlignmentHorizontalValues.Center);

            // Dashboard Summary Strip
            ws.Cell(5, 1).Value = "Opening Balance";
            ws.Cell(5, 2).Value = s.OpeningBalance;
            ws.Cell(5, 3).Value = "Advance Taken";
            ws.Cell(5, 4).Value = s.AdvanceTaken;
            ws.Cell(5, 5).Value = "Total Expense";
            ws.Cell(5, 6).Value = s.TotalExpense;
            ws.Cell(5, 7).Value = "Current Balance";
            ws.Cell(5, 8).Value = s.ClosingBalance;

            ws.Range(5, 1, 5, 8).Style.Font.SetBold(true);
            foreach (var col in new[] { 2, 4, 6, 8 })
            {
                ws.Cell(5, col).Style.NumberFormat.Format = "#,##0.00";
                ws.Cell(5, col).Style.Fill.SetBackgroundColor(XLColor.FromHtml("#EEF5FF"));
            }

            // Table Header
            int headerRow = 7;
            string[] headers =
            {
                "SL", "Date", "Type", "Employee", "Voucher / OFR No",
                "Job No", "Customer", "Expense Head / Particulars",
                "Advance (Dr)", "Expense (Cr)", "Running Balance"
            };

            for (int c = 0; c < headers.Length; c++)
            {
                var cell = ws.Cell(headerRow, c + 1);
                cell.Value = headers[c];
                cell.Style.Font.SetBold(true);
                cell.Style.Font.SetFontColor(XLColor.White);
                cell.Style.Fill.SetBackgroundColor(XLColor.FromHtml("#1B4F72"));
                cell.Style.Alignment.SetHorizontal(c >= 8 ? XLAlignmentHorizontalValues.Right : XLAlignmentHorizontalValues.Left);
            }

            int r = headerRow + 1;

            // Opening Balance Row
            ws.Cell(r, 1).Value = "—";
            ws.Cell(r, 2).Value = $"{s.FromDate:dd/MM/yyyy}";
            ws.Cell(r, 3).Value = "Opening";
            ws.Cell(r, 4).Value = s.EmployeeName;
            ws.Cell(r, 8).Value = $"Opening Balance (Before {s.FromDate:dd/MM/yyyy})";
            ws.Cell(r, 11).Value = s.OpeningBalance;
            ws.Cell(r, 11).Style.NumberFormat.Format = "#,##0.00";
            ws.Range(r, 1, r, 11).Style.Font.SetBold(true);
            ws.Range(r, 1, r, 11).Style.Fill.SetBackgroundColor(XLColor.FromHtml("#F1F5F9"));
            r++;

            foreach (var item in data.Rows)
            {
                ws.Cell(r, 1).Value = item.RowNum;
                ws.Cell(r, 2).Value = item.TxDate;
                ws.Cell(r, 2).Style.DateFormat.Format = "dd/MM/yyyy hh:mm AM/PM";
                ws.Cell(r, 3).Value = item.TxType;
                ws.Cell(r, 4).Value = item.EmployeeName;
                ws.Cell(r, 5).Value = (!string.IsNullOrWhiteSpace(item.VoucherNo) && !string.Equals(item.VoucherOrOfrNo, item.VoucherNo, StringComparison.OrdinalIgnoreCase))
                    ? $"{item.VoucherOrOfrNo}\n{item.VoucherNo}"
                    : (item.VoucherOrOfrNo ?? "");
                ws.Cell(r, 6).Value = item.JobNo ?? "";
                ws.Cell(r, 7).Value = item.CustomerName ?? "";
                ws.Cell(r, 8).Value = item.ExpenseHead ?? "";
                ws.Cell(r, 9).Value = item.AdvanceAmount;
                ws.Cell(r, 10).Value = item.ExpenseAmount;
                ws.Cell(r, 11).Value = item.RunningBalance;

                ws.Cell(r, 9).Style.NumberFormat.Format = "#,##0.00";
                ws.Cell(r, 10).Style.NumberFormat.Format = "#,##0.00";
                ws.Cell(r, 11).Style.NumberFormat.Format = "#,##0.00";
                ws.Cell(r, 11).Style.Font.SetBold(true);

                if (string.Equals(item.TxType, "Advance", StringComparison.OrdinalIgnoreCase))
                {
                    ws.Range(r, 1, r, 11).Style.Fill.SetBackgroundColor(XLColor.FromHtml("#EAFAF1"));
                }
                r++;
            }

            // Totals Row
            ws.Cell(r, 8).Value = "Total (Filtered Period):";
            ws.Cell(r, 8).Style.Font.SetBold(true);
            ws.Cell(r, 9).Value = data.Rows.Sum(x => x.AdvanceAmount);
            ws.Cell(r, 10).Value = data.Rows.Sum(x => x.ExpenseAmount);
            ws.Cell(r, 11).Value = s.ClosingBalance;
            ws.Range(r, 8, r, 11).Style.Font.SetBold(true);
            ws.Range(r, 9, r, 11).Style.NumberFormat.Format = "#,##0.00";
            ws.Range(r, 1, r, 11).Style.Fill.SetBackgroundColor(XLColor.FromHtml("#F2F4F4"));

            ws.Columns().AdjustToContents();

            using var ms = new MemoryStream();
            wb.SaveAs(ms);
            return ms.ToArray();
        }

        public async Task<byte[]> GeneratePdfAsync(EmployeeAdvanceReportFilterVM filter)
        {
            filter ??= new EmployeeAdvanceReportFilterVM();
            var data = await ExecuteSpAsync(filter, 1, 0);
            var s = data.Summary;

            var doc = Document.Create(container =>
            {
                container.Page(page =>
                {
                    page.Size(PageSizes.A4.Landscape());
                    page.Margin(18);
                    page.DefaultTextStyle(x => x.FontSize(8.5f));

                    page.Header().Column(col =>
                    {
                        col.Item().AlignCenter().Text(s.CompanyName).Bold().FontSize(13).FontColor("#1B4F72");
                        col.Item().AlignCenter().Text("Employee Advance & Job-Wise Expense Report").Bold().FontSize(10);
                        col.Item().AlignCenter().Text(
                            $"Employee: {s.EmployeeName}  |  Branch: {s.BranchName}  |  Period: {s.FromDate:dd/MM/yyyy} to {s.ToDate:dd/MM/yyyy}")
                            .FontSize(8.5f).FontColor("#444444");

                        col.Item().PaddingTop(6).Row(row =>
                        {
                            void AddCard(string label, decimal amount, string bgHex)
                            {
                                row.RelativeItem().PaddingRight(4).Border(0.5f).BorderColor("#D0D7DE").Background(bgHex).Padding(5).Column(c =>
                                {
                                    c.Item().Text(label).FontSize(7.5f).FontColor("#555555");
                                    c.Item().Text($"{amount:N2}").Bold().FontSize(9.5f).FontColor("#111111");
                                });
                            }

                            AddCard("Opening Balance", s.OpeningBalance, "#F8FAFC");
                            AddCard("Advance Taken", s.AdvanceTaken, "#ECFDF5");
                            AddCard("Total Expense", s.TotalExpense, "#FEF2F2");
                            AddCard("Current Balance", s.ClosingBalance, "#EFF6FF");
                        });

                        col.Item().PaddingBottom(6);
                    });

                    page.Content().Table(table =>
                    {
                        table.ColumnsDefinition(cols =>
                        {
                            cols.ConstantColumn(28);   // SL
                            cols.ConstantColumn(55);   // Date
                            cols.ConstantColumn(45);   // Type
                            cols.RelativeColumn(1.4f); // Employee
                            cols.RelativeColumn(1.2f); // Voucher / OFR
                            cols.RelativeColumn(1.2f); // Job No
                            cols.RelativeColumn(1.2f); // Customer
                            cols.RelativeColumn(1.6f); // Expense Head
                            cols.ConstantColumn(65);   // Advance
                            cols.ConstantColumn(65);   // Expense
                            cols.ConstantColumn(72);   // Balance
                        });

                        table.Header(header =>
                        {
                            void H(string txt, bool right = false)
                            {
                                var cell = header.Cell().Background("#1B4F72").Padding(4);
                                if (right) cell.AlignRight().Text(txt).Bold().FontColor("#FFFFFF").FontSize(8);
                                else cell.Text(txt).Bold().FontColor("#FFFFFF").FontSize(8);
                            }

                            H("SL");
                            H("Date");
                            H("Type");
                            H("Employee");
                            H("Voucher / OFR");
                            H("Job No");
                            H("Customer");
                            H("Expense Head");
                            H("Advance", true);
                            H("Expense", true);
                            H("Balance", true);
                        });

                        // Opening Balance Row
                        void COpen(string txt, bool right = false)
                        {
                            var cell = table.Cell().BorderBottom(0.5f).BorderColor("#CBD5E1").Background("#F1F5F9").Padding(3);
                            var t = right ? cell.AlignRight().Text(txt) : cell.Text(txt);
                            t.FontSize(7.8f).Bold();
                        }
                        COpen("—");
                        COpen($"{s.FromDate:dd/MM/yyyy}");
                        COpen("Opening");
                        COpen(s.EmployeeName);
                        COpen("—");
                        COpen("—");
                        COpen("—");
                        COpen($"Opening Balance (Before {s.FromDate:dd/MM/yyyy})");
                        COpen("-", true);
                        COpen("-", true);
                        COpen($"{s.OpeningBalance:N2}", true);

                        foreach (var item in data.Rows)
                        {
                            var bg = string.Equals(item.TxType, "Advance", StringComparison.OrdinalIgnoreCase)
                                ? "#F0FDF4"
                                : (item.RowNum % 2 == 0 ? "#FAFAFA" : "#FFFFFF");

                            void C(string txt, bool right = false, bool bold = false)
                            {
                                var cell = table.Cell().BorderBottom(0.5f).BorderColor("#E5E7EB").Background(bg).Padding(3);
                                var t = right ? cell.AlignRight().Text(txt) : cell.Text(txt);
                                t.FontSize(7.8f);
                                if (bold) t.Bold();
                            }

                            C(item.RowNum.ToString());
                            C($"{item.TxDate:dd/MM/yyyy}\n{item.TxDate:hh:mm tt}");
                            C(item.TxType, false, true);
                            C(item.EmployeeName);
                            C((!string.IsNullOrWhiteSpace(item.VoucherNo) && !string.Equals(item.VoucherOrOfrNo, item.VoucherNo, StringComparison.OrdinalIgnoreCase))
                                ? $"{item.VoucherOrOfrNo}\n{item.VoucherNo}"
                                : (item.VoucherOrOfrNo ?? ""));
                            C(item.JobNo ?? "");
                            C(item.CustomerName ?? "");
                            C(item.ExpenseHead ?? "");
                            C(item.AdvanceAmount > 0 ? $"{item.AdvanceAmount:N2}" : "-", true);
                            C(item.ExpenseAmount > 0 ? $"{item.ExpenseAmount:N2}" : "-", true);
                            C($"{item.RunningBalance:N2}", true, true);
                        }
                    });

                    page.Footer().Row(row =>
                    {
                        row.RelativeItem().Text($"Generated: {DateTime.Now:dd/MM/yyyy hh:mm tt}").FontSize(7.5f).FontColor("#666666");
                        row.RelativeItem().AlignRight().Text(x =>
                        {
                            x.Span("Page ").FontSize(7.5f);
                            x.CurrentPageNumber().FontSize(7.5f);
                            x.Span(" of ").FontSize(7.5f);
                            x.TotalPages().FontSize(7.5f);
                        });
                    });
                });
            });

            return doc.GeneratePdf();
        }
    }
}
