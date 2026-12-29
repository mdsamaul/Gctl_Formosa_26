namespace GCTL.Core.ViewModels.OFRSection.OFRShared
{
    #region Grid request
    /// <summary>Filters sent by the top grid. Lists are comma separated.</summary>
    public class OfrGridFilterVM
    {
        public string? CustomerId { get; set; }
        public string? ShipmentModeId { get; set; }
        public string? Branch { get; set; }
        public string? Port { get; set; }
        public string? JobStatus { get; set; }
        public string? DateFrom { get; set; }
        public string? DateTo { get; set; }
        public string? EditOfrNo { get; set; }
    }
    #endregion

    #region Load a job
    public class OfrJobVM
    {
        public OfrJobHeaderVM? Header { get; set; }
        public List<OfrJobLineVM> Lines { get; set; } = new();
        public List<OfrAccountVM> Accounts { get; set; } = new();
    }

    public class OfrJobHeaderVM
    {
        public string? OFRNo { get; set; }
        public string? JobNo { get; set; }
        public DateTime? OFRDate { get; set; }
        public string? CustomerID { get; set; }
        public string? CustomerName { get; set; }
        public string? InvoiceNo { get; set; }
        public decimal? Quantity { get; set; }
        public decimal? Weight { get; set; }
        public decimal? LCValue { get; set; }
        public string? MaterialDescription { get; set; }
        public string? ShipmentModeID { get; set; }
        public string? ShipmentMode { get; set; }
        public string? VoucherNo { get; set; }
        public DateTime? VoucherDate { get; set; }
        public DateTime? AdvanceDate { get; set; }
        public bool IsApproved { get; set; }
    }

    public class OfrJobLineVM
    {
        public string? DetailsID { get; set; }
        public string? SerialNo { get; set; }
        public string? HeadName { get; set; }
        public string? IsReceivable { get; set; }
        public string? ServiceTypeName { get; set; }
        public string? Remarks { get; set; }
        public decimal ReqAmount { get; set; }
        public decimal ApprovedAmount { get; set; }
        public decimal AdjustAmount { get; set; }
        public decimal ConfirmAmount { get; set; }
        public string? CashBank { get; set; }
        public string? BankAccount { get; set; }
    }

    /// <summary>One entry of the Cash, Bank or Employee list.</summary>
    public class OfrAccountVM
    {
        public string? Source { get; set; }
        public string? Value { get; set; }
        public string? Text { get; set; }
    }
    #endregion

    #region Preview and save
    public class OfrPostRequestVM
    {
        public string? OFRNo { get; set; }
        public string? VoucherDate { get; set; }
        public List<OfrPostLineVM> Lines { get; set; } = new();
    }

    public class OfrPostLineVM
    {
        public string? Id { get; set; }
        public decimal? Amount { get; set; }
        public string? Source { get; set; }
        public string? Account { get; set; }
    }

    public class OfrPostResultVM
    {
        public bool Success { get; set; }
        public string? Message { get; set; }
        public string? VoucherEntryCodeNo { get; set; }
        public string? VoucherNo { get; set; }
        public DateTime? VoucherDate { get; set; }
        public string? Narration { get; set; }
        public string? CaseText { get; set; }
        public string? ReferenceNo { get; set; }        // bill or payment number
        public string? VoucherTypeName { get; set; }
        public decimal TotalDebit { get; set; }
        public decimal TotalCredit { get; set; }
        public int BillCount { get; set; }              // payment: bills settled by the amount
        public string? Bills { get; set; }
        public List<OfrJournalLineVM> Lines { get; set; } = new();
    }

    public class OfrJournalLineVM
    {
        public string? VoucherEntryCodeNo { get; set; }
        public int SN { get; set; }
        public string? AccCode { get; set; }
        public string? AccName { get; set; }
        public decimal Debit { get; set; }
        public decimal Credit { get; set; }
    }
    #endregion

    #region Voucher report and job ledger
    public class OfrVoucherReportVM
    {
        public string? CompanyName { get; set; }
        public string? Address { get; set; }
        public string? Phone { get; set; }
        public string? Email { get; set; }
        public List<OfrVoucherVM> Vouchers { get; set; } = new();
        public List<OfrLedgerLineVM> Ledger { get; set; } = new();
    }

    public class OfrVoucherVM
    {
        public string? VoucherEntryCodeNo { get; set; }
        public string? VoucherNo { get; set; }
        public DateTime? VoucherDate { get; set; }
        public string? VoucherTypeName { get; set; }
        public string? Narration { get; set; }
        public bool IsAdjust { get; set; }
        public string? OFRNo { get; set; }
        public string? JobNo { get; set; }
        public string? ReferenceNo { get; set; }        // bill or payment number
        public string? CustomerName { get; set; }
        public string? ShipmentMode { get; set; }       // payment mode on a receipt
        public string? Status { get; set; }
        public string? PreparedBy { get; set; }
        public string? ApprovedByName { get; set; }
        public decimal TotalDebit { get; set; }
        public decimal TotalCredit { get; set; }
        public string? AmountInWords { get; set; }
        public List<OfrJournalLineVM> Lines { get; set; } = new();
    }

    public class OfrLedgerLineVM
    {
        public string? AccCode { get; set; }
        public string? AccName { get; set; }
        public DateTime? VoucherDate { get; set; }
        public string? VoucherNo { get; set; }
        public string? Narration { get; set; }
        public string? CounterHead { get; set; }
        public decimal Debit { get; set; }
        public decimal Credit { get; set; }
        public decimal Balance { get; set; }
    }
    #endregion
}
