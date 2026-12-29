using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using ClosedXML.Excel;

namespace GCTL.Service.OFRReport
{
    /// <summary>Operational Fund Requisition, Approval and Final report in Excel, with the layout of the PDF. One sheet per requisition.</summary>
    internal static class OFRReportExcel
    {
        private const int Last = 6;                     // columns A to F
        private const string Money = "#,##0.00";

        public static byte[] Build(List<OFRReportMasterDTO> reports, byte[]? logo, string printUser)
        {
            using var workbook = new XLWorkbook();
            var names = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

            if (reports.Count == 0)
                workbook.Worksheets.Add("OFR Report").Cell(1, 1).Value = "No matching records found.";

            foreach (var report in reports)
                Write(workbook.Worksheets.Add(SheetName(report.OfrNo, names)), report, logo, printUser);

            using var stream = new MemoryStream();
            workbook.SaveAs(stream);
            return stream.ToArray();
        }

        private static void Write(IXLWorksheet ws, OFRReportMasterDTO m, byte[]? logo, string printUser)
        {
            ws.Style.Font.FontName = "Arial";
            ws.Style.Font.FontSize = 9;
            double[] widths = { 16, 26, 14, 18, 20, 20 };
            for (int i = 0; i < widths.Length; i++) ws.Column(i + 1).Width = widths[i];

            // heading
            string address = string.IsNullOrWhiteSpace(m.CompanyAddress) ? "21, Hazaribagh, Dhaka-1209" : m.CompanyAddress;
            if (!string.IsNullOrWhiteSpace(m.BranchName)) address = m.BranchName + " - " + address;
            Heading(ws, 1, string.IsNullOrWhiteSpace(m.OrganizationName) ? "Formosa Logistics Limited" : m.OrganizationName, 13, true);
            Heading(ws, 2, address, 8.5, false);
            Heading(ws, 3, m.OFRReportType, 11, true);
            Text(ws, 4, Last, m.ShipmentMode, true, XLAlignmentHorizontalValues.Right);
            if (logo is { Length: > 0 })
            {
                using var image = new MemoryStream(logo);
                var picture = ws.AddPicture(image).MoveTo(ws.Cell(1, 1), 4, 4);
                picture.Width = 112;
                picture.Height = 34;
            }

            // requisition details
            int row = 5;
            void Detail(string k1, string? v1, bool bold, string k2, string? v2)
            {
                Text(ws, row, 1, k1 + " :", true, XLAlignmentHorizontalValues.Right);
                ws.Range(row, 2, row, 3).Merge();
                Text(ws, row, 2, v1, bold);
                Text(ws, row, 4, k2 + " :", true, XLAlignmentHorizontalValues.Right);
                ws.Range(row, 5, row, Last).Merge();
                Text(ws, row, 5, v2, false);
                Box(ws.Range(row, 1, row, 3));
                Box(ws.Range(row, 4, row, Last));
                row++;
            }
            Detail("Requisition No.", m.OfrNo, true, "Requisition Date", m.Date);
            Detail("Customer Name", m.CustomerName, true, "Quantity", m.Quantity);
            Detail("Invoice No.", m.InvoiceNo, false, "Date", m.Date);
            Detail("Job No.", m.JobNo, true, "LC Value", m.LCValue);
            Detail("B/L No", m.BLNo, false, "Weight", m.Weight);
            row++;

            // expenses
            foreach (var group in m.ServiceGroups)
            {
                Text(ws, row++, 1, group.ServiceTypeName, true);
                row = Expenses(ws, row, "Receiptable Expenses", "SL No.", group.ReceiptableExpenses, group.ReceiptableSubTotalReq, group.ReceiptableSubTotalApp);
                row = Expenses(ws, row, "Non Receiptable Expenses", "SN", group.NonReceiptableExpenses, group.NonReceiptableSubTotalReq, group.NonReceiptableSubTotalApp);
            }

            // totals
            void Total(string label, decimal requisition, decimal approved, bool bold)
            {
                Text(ws, row, 4, label + " :", true, XLAlignmentHorizontalValues.Right);
                Amount(ws, row, 5, requisition, bold);
                Amount(ws, row, 6, approved, bold);
                row++;
            }
            Total("TOT Rece.", m.TotReceiptableReq, m.TotReceiptableApp, false);
            Total("TOT Non Rece.", m.TotNonReceiptableReq, m.TotNonReceiptableApp, false);
            Total("TOT Transport", m.TotTransportReq, m.TotTransportApp, false);
            Total("GT", m.GrandTotalReq, m.GrandTotalApp, true);
            ws.Range(row - 1, 5, row - 1, 6).Style.Border.SetTopBorder(XLBorderStyleValues.Thin);
            ws.Range(row - 1, 5, row - 1, 6).Style.Border.SetBottomBorder(XLBorderStyleValues.Double);
            row++;

            Text(ws, row, 1, "In words:", true);
            ws.Range(row, 2, row, Last).Merge();
            Text(ws, row, 2, m.InWords, false);
            row += 3;

            // signatures
            Text(ws, row, 1, "Custom: " + m.CustomUser, true);
            Text(ws, row + 1, 1, "Jety/Warehouse:", true);
            Text(ws, row + 2, 1, "Transport:", true);
            Text(ws, row + 2, Last, m.ApproveBy, false, XLAlignmentHorizontalValues.Center);
            row += 3;
            string[] signs = { "Prepared By", "", "Received By", "Checked By", "Certified By", "Approve By" };
            for (int i = 0; i < signs.Length; i++)
            {
                if (signs[i].Length == 0) continue;
                Text(ws, row, i + 1, signs[i], true, XLAlignmentHorizontalValues.Center);
                ws.Range(row, i + 1, row, i + 1).Style.Border.SetTopBorder(XLBorderStyleValues.Thin);
            }
            row += 3;

            Heading(ws, row++, "N.B: THIS IS A COMPUTER GENERATED BILL. SIGNATURE IS NOT MANDATORY", 7.5, true);
            Text(ws, row, 1, "Print Date Time: " + m.PrintDateTime, false);
            Text(ws, row, Last, "Print By: " + (string.IsNullOrWhiteSpace(printUser) ? m.PrintBy : printUser), false, XLAlignmentHorizontalValues.Right);

            ws.PageSetup.PaperSize = XLPaperSize.A4Paper;
            ws.PageSetup.PageOrientation = XLPageOrientation.Portrait;
            ws.PageSetup.FitToPages(1, 0);
        }

        private static int Expenses(IXLWorksheet ws, int row, string title, string serial, List<OFRExpenseItemDTO> items, decimal requisition, decimal approved)
        {
            if (items.Count == 0) return row;
            Text(ws, row++, 2, title, true);
            int first = row;
            void Line(string sn, string head, bool bold)
            {
                Text(ws, row, 1, sn, bold, XLAlignmentHorizontalValues.Center);
                ws.Range(row, 2, row, 4).Merge();
                Text(ws, row, 2, head, bold);
            }

            Line(serial, "Expense Head", true);
            Text(ws, row, 5, "Requisition Amount", true, XLAlignmentHorizontalValues.Right);
            Text(ws, row++, 6, "App: Amount", true, XLAlignmentHorizontalValues.Right);
            for (int i = 0; i < items.Count; i++)
            {
                Line((i + 1).ToString(), items[i].ExpenseHead, false);
                Amount(ws, row, 5, items[i].RequisitionAmount, false);
                Amount(ws, row++, 6, items[i].ApprovalAmount, false);
            }
            ws.Range(row, 1, row, 4).Merge();
            Text(ws, row, 1, "Sub Total", true, XLAlignmentHorizontalValues.Right);
            Amount(ws, row, 5, requisition, true);
            Amount(ws, row, 6, approved, true);
            Box(ws.Range(first, 1, row, Last));
            return row + 2;
        }

        private static void Heading(IXLWorksheet ws, int row, string text, double size, bool bold)
        {
            ws.Cell(row, 1).Value = text;
            ws.Range(row, 1, row, Last).Merge().Style.Font.SetBold(bold).Font.SetFontSize(size).Alignment.SetHorizontal(XLAlignmentHorizontalValues.Center);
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

        private static void Box(IXLRange range)
        {
            range.Style.Border.SetOutsideBorder(XLBorderStyleValues.Thin);
            range.Style.Border.SetInsideBorder(XLBorderStyleValues.Thin);
        }

        /// <summary>Excel allows 31 characters and no / : * ? [ ] in a sheet name.</summary>
        internal static string SheetName(string? text, HashSet<string> used)
        {
            string name = new string((text ?? "").Select(c => "/\\:*?[]'".IndexOf(c) >= 0 ? '-' : c).ToArray()).Trim('-', ' ');
            if (name.Length == 0) name = "Report";
            if (name.Length > 28) name = name[^28..];                       // the running number is at the end
            string result = name;
            for (int i = 2; !used.Add(result); i++) result = name.Length > 26 ? name[..26] + "_" + i : name + "_" + i;
            return result;
        }
    }
}
