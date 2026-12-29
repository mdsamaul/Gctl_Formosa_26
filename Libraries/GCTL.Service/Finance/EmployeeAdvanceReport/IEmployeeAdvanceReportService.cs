using System.Collections.Generic;
using System.Threading.Tasks;
using GCTL.Core.ViewModels;
using GCTL.Core.ViewModels.Finance.EmployeeAdvanceReport;

namespace GCTL.Service.Finance.EmployeeAdvanceReport
{
    public interface IEmployeeAdvanceReportService
    {
        Task<List<CommonSelectVM>> GetCompaniesAsync();
        Task<List<CommonSelectVM>> GetBranchesAsync(string? companyCode = null);
        Task<List<CommonSelectVM>> GetEmployeeAdvanceAccountsAsync();
        Task<EmployeeAdvanceReportResponseVM> GetReportAsync(EmployeeAdvanceReportFilterVM filter);
        Task<EmployeeAdvanceVoucherModalVM?> GetVoucherDetailsAsync(string voucherNo);
        Task<EmployeeAdvanceOfrModalVM?> GetOfrDetailsAsync(string ofrNo);
        Task<byte[]> ExportExcelAsync(EmployeeAdvanceReportFilterVM filter);
        Task<byte[]> GeneratePdfAsync(EmployeeAdvanceReportFilterVM filter);
    }
}
