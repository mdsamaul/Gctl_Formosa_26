using GCTL.Core.ViewModels.Common;
using System.Collections.Generic;

namespace GCTL.Core.ViewModels.CustomerJobPortal
{
    public class PendingJobPageViewModel
    {
        public PendingJobSummaryDto Summary { get; set; } = new();
        public PendingJobFilterRequestDto Filter { get; set; } = new();
        public string LoggedInCustomerId { get; set; } = string.Empty;
        public string LoggedInCustomerName { get; set; } = string.Empty;
        public List<CommonSelectModel> Customers { get; set; } = new();
        public List<CommonSelectModel> PortTypes { get; set; } = new();
        public List<CommonSelectModel> ShipmentTypes { get; set; } = new();
        public List<CommonSelectModel> JobPrefixes { get; set; } = new();
    }
}
