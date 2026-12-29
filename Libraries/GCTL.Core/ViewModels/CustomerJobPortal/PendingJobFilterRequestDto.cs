namespace GCTL.Core.ViewModels.CustomerJobPortal
{
    public class PendingJobFilterRequestDto
    {
        public string? FromDate { get; set; }
        public string? ToDate { get; set; }
        public string? CustomerId { get; set; }
        public string? JobNoPrefix { get; set; }
        public string? PortTypeId { get; set; }
        public string? ShipmentTypeId { get; set; }
        public string? ShipmentStatus { get; set; } = "Pending";
        public string? Mode { get; set; } // "Air" or "Sea" (auto-detected from ShipmentTypeId if null)
        public string? SearchTerm { get; set; }
        public int PageNumber { get; set; } = 1;
        public int PageSize { get; set; } = 10;
    }
}
