using System.Collections.Generic;

namespace GCTL.Core.ViewModels.PaymentReceiveEntry
{
    public class CustomerDueInvoiceViewModel
    {
        public string CustomerId { get; set; } = string.Empty;
        public string? CustomerAddress { get; set; }
        public string BillNo { get; set; } = string.Empty;
        public string? BillDate { get; set; }
        public decimal? BillAmount { get; set; }
        public decimal? Received { get; set; }
        public decimal? Due { get; set; }
        public decimal? DueBefore { get; set; }     // due of all older bills
        public decimal? TotalDue { get; set; }
    }

    public class DueInvoicePage
    {
        public int TotalCount { get; set; }
        public int FilteredCount { get; set; }
        public decimal TotalAmount { get; set; }
        public decimal TotalDue { get; set; }
        public List<CustomerDueInvoiceViewModel> Data { get; set; } = new();
    }
}
