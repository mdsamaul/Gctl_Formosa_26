using GCTL.Core.DataTables;

namespace GCTL.Core.ViewModels.OFRSection.OFRAdjustApproval
{
    public class OFRAdjustApprovalBottomGridVM
    {
        public decimal TC { get; set; }
        [Searchable] public string? OFRNo { get; set; }
        [Searchable] public DateTime? OFRDate { get; set; }
        [Searchable] public string? JobNo { get; set; }
        [Searchable] public string? CustomerName { get; set; }
        [Searchable] public string? ShipmentMode { get; set; }
        [Searchable] public string? BillingAddress { get; set; }
        public string? CustomerID { get; set; }
        public string? ShipmentModeID { get; set; }

        // Journal voucher of this requisition
        public string? VoucherEntryCodeNo { get; set; }
        public string? VoucherNo { get; set; }
        public DateTime? VoucherDate { get; set; }
        public decimal? VoucherAmount { get; set; }
        public string? VoucherStatus { get; set; }
    }
}
