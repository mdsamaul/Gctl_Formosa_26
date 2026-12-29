namespace GCTL.Core.ViewModels.CustomerJobPortal
{
    public class PendingJobItemDto
    {
        public long Sl { get; set; }
        public string JobNo { get; set; } = string.Empty;
        public string JobDate { get; set; } = string.Empty;
        public string ExpenseType { get; set; } = string.Empty;
        public string PortName { get; set; } = string.Empty;
        public string DocReceivedDate { get; set; } = string.Empty;
        public string InvoiceNo { get; set; } = string.Empty;
        public decimal? InvoiceValue { get; set; }
        public string CurrencySymbol { get; set; } = "$";
        public string CurrencyName { get; set; } = "USD";
        public string CurrencyId { get; set; } = string.Empty;
        public string MaterialNamePkgsQty { get; set; } = string.Empty;
        public string ExpressNameCountry { get; set; } = string.Empty;
        public string LcNo { get; set; } = string.Empty;
        public string HawbNo { get; set; } = string.Empty;
        public string MawbNo { get; set; } = string.Empty;
        public string ShipmentStatus { get; set; } = "Pending";
        public string EtdDate { get; set; } = string.Empty;
        public string FlightActualDeliveryDate { get; set; } = string.Empty;
        public string ArrivalNoticeRcvdExpressDate { get; set; } = string.Empty;
        public string DocsBankSignDate { get; set; } = string.Empty;
        public string BeNo { get; set; } = string.Empty;
        public string BeDate { get; set; } = string.Empty;
        public string ActualDeliveryDate { get; set; } = string.Empty;
        public string Remarks { get; set; } = string.Empty;
        public string CustomerId { get; set; } = string.Empty;
        public string CustomerName { get; set; } = string.Empty;

        // Sea Freight specific columns (JobStatus (5).xls)
        public string ContainerPkgs { get; set; } = string.Empty;
        public string Shipper { get; set; } = string.Empty;
        public string BillNo { get; set; } = string.Empty;
        public string FinalIgmRecDt { get; set; } = string.Empty;
        public string ShipArrivedDate { get; set; } = string.Empty;
        public string DischargeDate { get; set; } = string.Empty;
        public string EstimatedDeliveryDate { get; set; } = string.Empty;
        public string Term { get; set; } = string.Empty;
        public string VesselName { get; set; } = string.Empty;
        public string ContainerNo { get; set; } = string.Empty;
        public string FreightForwarder { get; set; } = string.Empty;
    }
}
