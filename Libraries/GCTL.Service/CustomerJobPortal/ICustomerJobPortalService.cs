using GCTL.Core.ViewModels.Common;
using GCTL.Core.ViewModels.CustomerJobPortal;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;

namespace GCTL.Service.CustomerJobPortal
{
    public interface ICustomerJobPortalService
    {
        Task<PendingJobPagedResultDto> GetPendingJobsAsync(PendingJobFilterRequestDto filter, CancellationToken cancellationToken = default);
        Task<PendingJobSummaryDto> GetPendingJobSummaryAsync(string? customerId, string? shipmentTypeId = null, CancellationToken cancellationToken = default);
        Task<PendingJobSummaryDto> GetPendingJobSummaryAsync(PendingJobFilterRequestDto filter, CancellationToken cancellationToken = default);
        Task<List<PendingJobItemDto>> GetPendingJobExportDataAsync(PendingJobFilterRequestDto filter, CancellationToken cancellationToken = default);
        Task<PendingJobExportPreviewDto> GetPendingJobPreviewAsync(PendingJobFilterRequestDto filter, string format = "Excel", CancellationToken cancellationToken = default);
        Task<byte[]> GeneratePendingJobsExcelAsync(PendingJobFilterRequestDto filter, CancellationToken cancellationToken = default);
        Task<byte[]> GeneratePendingJobsPdfAsync(PendingJobFilterRequestDto filter, CancellationToken cancellationToken = default);
        Task<List<CommonSelectModel>> GetPortTypesAsync(CancellationToken cancellationToken = default);
        Task<List<CommonSelectModel>> GetShipmentTypesAsync(CancellationToken cancellationToken = default);
        Task<List<CommonSelectModel>> GetJobPrefixesAsync(CancellationToken cancellationToken = default);
        Task<List<CommonSelectModel>> GetCustomersAsync(CancellationToken cancellationToken = default);
    }
}
