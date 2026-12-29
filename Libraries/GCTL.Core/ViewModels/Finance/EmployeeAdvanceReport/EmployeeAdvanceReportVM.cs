using System;
using System.Collections.Generic;

namespace GCTL.Core.ViewModels.Finance.EmployeeAdvanceReport
{
    public class EmployeeAdvanceSummaryVM
    {
        public string EmployeeAccCode { get; set; } = "All";
        public string EmployeeName { get; set; } = "All Employees";
        public string CompanyName { get; set; } = "All Companies";
        public string BranchName { get; set; } = "All Branches";
        public DateTime FromDate { get; set; }
        public DateTime ToDate { get; set; }
        public decimal OpeningBalance { get; set; }
        public decimal AdvanceTaken { get; set; }
        public decimal TotalExpense { get; set; }
        public decimal ClosingBalance { get; set; }
        public int TotalRows { get; set; }
        public int AdvanceCount { get; set; }
        public int ExpenseCount { get; set; }
    }

    public class EmployeeAdvanceRowVM
    {
        public long RowNum { get; set; }
        public string TxType { get; set; } = string.Empty;
        public DateTime TxDate { get; set; }
        public string EmployeeAccCode { get; set; } = string.Empty;
        public string EmployeeName { get; set; } = string.Empty;
        public string? VoucherOrOfrNo { get; set; }
        public string? VoucherNo { get; set; }
        public string? JobNo { get; set; }
        public string? CustomerName { get; set; }
        public string? ExpenseHead { get; set; }
        public string? Remarks { get; set; }
        public decimal AdvanceAmount { get; set; }
        public decimal ExpenseAmount { get; set; }
        public decimal RunningBalance { get; set; }
    }

    public class EmployeeAdvanceReportResponseVM
    {
        public EmployeeAdvanceSummaryVM Summary { get; set; } = new();
        public List<EmployeeAdvanceRowVM> Rows { get; set; } = new();
        public int PageNumber { get; set; } = 1;
        public int PageSize { get; set; } = 25;
        public int TotalRows { get; set; }
        public int TotalPages => PageSize > 0 ? (int)Math.Ceiling((double)TotalRows / PageSize) : 1;
    }

    public class EmployeeAdvanceVoucherLineVM
    {
        public string AccCode { get; set; } = string.Empty;
        public string AccountName { get; set; } = string.Empty;
        public string? Description { get; set; }
        public decimal DebitAmount { get; set; }
        public decimal CreditAmount { get; set; }
    }

    public class EmployeeAdvanceVoucherModalVM
    {
        public string VoucherNo { get; set; } = string.Empty;
        public DateTime? VoucherDate { get; set; }
        public string? InvoiceNo { get; set; }
        public string? Narration { get; set; }
        public string? CreatedBy { get; set; }
        public string? ApprovedBy { get; set; }
        public DateTime? CreatedDate { get; set; }
        public string? SourceInfo { get; set; }
        public List<EmployeeAdvanceVoucherLineVM> Lines { get; set; } = new();
    }

    public class EmployeeAdvanceOfrLineVM
    {
        public string ExpenseHead { get; set; } = string.Empty;
        public string? ServiceType { get; set; }
        public string? PaymentMode { get; set; }
        public string? AccountName { get; set; }
        public decimal EstimatedAmount { get; set; }
        public decimal ActualAmount { get; set; }
        public decimal AdjustApprovalAmount { get; set; }
        public string? Remarks { get; set; }
    }

    public class EmployeeAdvanceOfrModalVM
    {
        public string OfrNo { get; set; } = string.Empty;
        public DateTime? OfrDate { get; set; }
        public DateTime? ApprovedDate { get; set; }
        public string? JobNo { get; set; }
        public string? CustomerName { get; set; }
        public string? ShipmentMode { get; set; }
        public string? ApprovedUser { get; set; }
        public List<EmployeeAdvanceOfrLineVM> Lines { get; set; } = new();
    }
}
