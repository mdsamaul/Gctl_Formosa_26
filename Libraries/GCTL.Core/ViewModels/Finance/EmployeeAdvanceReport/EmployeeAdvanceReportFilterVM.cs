using System;

namespace GCTL.Core.ViewModels.Finance.EmployeeAdvanceReport
{
    public class EmployeeAdvanceReportFilterVM
    {
        public string? CompanyCode { get; set; } = "001";
        public string? BranchCode { get; set; } = "All";
        public string? EmployeeAccCode { get; set; } = "All";
        public DateTime? FromDate { get; set; }
        public DateTime? ToDate { get; set; }
        public string? TxType { get; set; } = "All";
        public string? SearchText { get; set; }
        public int PageNumber { get; set; } = 1;
        public int PageSize { get; set; } = 25;
    }
}
