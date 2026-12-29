using ClosedXML.Excel;
using GCTL.Core.ViewModels.OFRSection.OFRShared;

namespace GCTL.Service.Finance.AccountPosting
{
    /// <summary>Vouchers in Excel, one sheet per voucher, with the layout of the Voucher Report.</summary>
    public static class VoucherExcel
    {
        public const string ContentType = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet";
        private const string Money = "#,##0.00;-#,##0.00;\"-\"";      // hyphen in place of 0.00

        public static byte[] Build(OfrVoucherReportVM report)
        {
            using var workbook = new XLWorkbook();
            foreach (var voucher in report.Vouchers)
            {
                var ws = workbook.Worksheets.Add($"{workbook.Worksheets.Count + 1} {voucher.VoucherNo}");
                double[] widths = { 21, 58, 18, 18 };
                for (int i = 0; i < widths.Length; i++) ws.Column(i + 1).Width = widths[i];

                Heading(ws, 1, string.IsNullOrWhiteSpace(report.CompanyName) ? "Formosa Logistics Limited" : report.CompanyName, 14, true);
                Heading(ws, 2, report.Address ?? "", 9, false);
                Heading(ws, 3, (voucher.VoucherTypeName ?? "Journal Voucher").ToUpper(), 11, true);
                Text(ws, 5, 3, "Voucher No.", true);
                Text(ws, 5, 4, voucher.VoucherNo, true);
                Text(ws, 6, 3, "Voucher Date", true);
                Text(ws, 6, 4, voucher.VoucherDate?.ToString("dd/MM/yyyy"), true);

                int row = 8;
                string[] titles = { "Acc Code", "Particulars", "Debit (Tk.)", "Credit (Tk.)" };
                for (int i = 0; i < titles.Length; i++) Text(ws, row, i + 1, titles[i], true, XLAlignmentHorizontalValues.Center);
                foreach (var line in voucher.Lines)
                {
                    row++;
                    Text(ws, row, 1, line.AccCode, false, XLAlignmentHorizontalValues.Center);
                    Text(ws, row, 2, line.Debit > 0 ? line.AccName + " Dr." : "To " + line.AccName, false);
                    Amount(ws, row, 3, line.Debit, false);
                    Amount(ws, row, 4, line.Credit, false);
                }
                row++;
                Text(ws, row, 2, "Total", true, XLAlignmentHorizontalValues.Right);
                Amount(ws, row, 3, voucher.TotalDebit, true);
                Amount(ws, row, 4, voucher.TotalCredit, true);
                ws.Range(8, 1, row, 4).Style.Border.SetOutsideBorder(XLBorderStyleValues.Thin);
                ws.Range(8, 1, row, 4).Style.Border.SetInsideBorder(XLBorderStyleValues.Thin);

                Note(ws, ++row, "In words: " + voucher.AmountInWords);
                Note(ws, ++row, "Narration: " + voucher.Narration);
                ws.PageSetup.FitToPages(1, 0);
            }

            using var stream = new MemoryStream();
            workbook.SaveAs(stream);
            return stream.ToArray();
        }

        private static void Heading(IXLWorksheet ws, int row, string text, double size, bool bold)
        {
            ws.Cell(row, 1).Value = text;
            ws.Range(row, 1, row, 4).Merge().Style.Font.SetBold(bold).Font.SetFontSize(size).Alignment.SetHorizontal(XLAlignmentHorizontalValues.Center);
        }

        private static void Text(IXLWorksheet ws, int row, int column, string? text, bool bold, XLAlignmentHorizontalValues align = XLAlignmentHorizontalValues.Left)
        {
            ws.Cell(row, column).Value = text ?? "";
            ws.Cell(row, column).Style.Font.SetBold(bold).Alignment.SetHorizontal(align);
        }

        private static void Amount(IXLWorksheet ws, int row, int column, decimal value, bool bold)
        {
            ws.Cell(row, column).Value = value;
            ws.Cell(row, column).Style.Font.SetBold(bold).Alignment.SetHorizontal(XLAlignmentHorizontalValues.Right);
            ws.Cell(row, column).Style.NumberFormat.Format = Money;
        }

        private static void Note(IXLWorksheet ws, int row, string text)
        {
            ws.Cell(row, 1).Value = text;
            var range = ws.Range(row, 1, row, 4).Merge();
            range.Style.Alignment.WrapText = true;
            range.Style.Alignment.Vertical = XLAlignmentVerticalValues.Top;
            range.Style.Border.SetOutsideBorder(XLBorderStyleValues.Thin);
            ws.Row(row).Height = 15 * (1 + text.Length / 105);
        }
    }
}
