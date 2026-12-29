using System.Data;
using System.Text.Json;
using Dapper;
using GCTL.Core.Data;
using GCTL.Core.DataTables;
using GCTL.Core.ViewModels.Accounts;
using GCTL.Core.ViewModels.OFRSection.OFRShared;
using GCTL.Core.ViewModels.PaymentReceiveEntry;
using GCTL.Data.Models;
using GCTL.Service.Finance.AccountPosting;
using Microsoft.Data.SqlClient;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Configuration;

namespace GCTL.Service.PaymentReceiveEntry
{
    public class PaymentReceiveEntryService : IPaymentReceiveEntryService
    {
        private const string GridProcedure = "dbo.usp_PaymentReceive_GetGrid";
        private const string PostProcedure = "dbo.usp_PaymentReceive_SaveAndPost";

        private readonly IDbConnection _db;
        private readonly string _connectionString;
        private readonly IRepository<CoreAccessCode> _accessCodeRepository;

        public PaymentReceiveEntryService(IDbConnection db, IConfiguration configuration, IRepository<CoreAccessCode> accessCodeRepository)
        {
            _db = db;
            _connectionString = configuration.GetConnectionString("connection")
                ?? throw new InvalidOperationException("Connection string 'connection' not found.");
            _accessCodeRepository = accessCodeRepository;
        }

        #region Grids
        public Task<PaginationResponse<CustomerPaymentListViewModel>> GetCustomersAsync(PaginationRequest request, string? customerId) =>
            AccountPosting.PageAsync<CustomerPaymentListViewModel>(_db, GridProcedure, request, new DynamicParameters(new { Grid = "CUSTOMER", CustomerId = customerId }));

        /// <summary>One page of the unpaid bills of a customer, oldest first, with the totals of all of them.</summary>
        public async Task<DueInvoicePage> GetDueInvoicesAsync(PaginationRequest request, string customerId, string? editingPaymentId)
        {
            using var result = await _db.QueryMultipleAsync(GridProcedure,
                new
                {
                    Grid = "DUE",
                    CustomerId = customerId.Trim(),
                    PaymentId = editingPaymentId,
                    PageNumber = Math.Max(1, request.PageNumber),
                    PageSize = Math.Clamp(request.PageSize, 1, 100),
                    request.SearchTerm
                },
                commandType: CommandType.StoredProcedure, commandTimeout: 60);
            var page = await result.ReadFirstAsync<DueInvoicePage>();
            page.Data = (await result.ReadAsync<CustomerDueInvoiceViewModel>()).ToList();
            return page;
        }

        public Task<PaginationResponse<PaymentReceivedGridItemViewModel>> GetPaymentsAsync(PaginationRequest request, string? fromDate, string? toDate, string? customerId) =>
            AccountPosting.PageAsync<PaymentReceivedGridItemViewModel>(_db, GridProcedure, request, new DynamicParameters(new
            {
                Grid = "RECEIVED",
                CustomerId = customerId,
                DateFrom = AccountPosting.ParseDate(fromDate),
                DateTo = AccountPosting.ParseDate(toDate)
            }));
        #endregion

        #region Preview, save and delete
        public Task<OfrPostResultVM> PreviewJournalAsync(PaymentReceiveEntrySetupViewModel model) => PostAsync("PREVIEW", model);

        public Task<OfrPostResultVM> SaveAsync(PaymentReceiveEntrySetupViewModel model) => PostAsync("SAVE", model);

        public Task<OfrPostResultVM> DeleteAsync(List<string> ids, UserInfoViewModel? user) =>
            AccountPosting.PostAsync(_db, PostProcedure, "DELETE", "PaymentIdsJson", ids,
                new PostingUser(user?.Username, user?.EmployeeId, user?.CompanyCode, user?.IPAddress, user?.MacAddress));

        private Task<OfrPostResultVM> PostAsync(string action, PaymentReceiveEntrySetupViewModel m)
        {
            var payment = new
            {
                tc = m.Tc,
                paymentReceiveId = m.PaymentReceiveId,
                paymentReceiveDate = m.PaymentReceiveDate?.ToString("yyyy-MM-dd"),
                mrNo = m.MrNo,
                mrDate = m.MrDate?.ToString("yyyy-MM-dd"),
                customerId = m.CustomerId,
                againstBillList = m.AgainstBillList,
                paymentTypeId = m.PaymentTypeId,
                paymentModeCode = m.PaymentModeCode,
                depositedACNo = m.DepositedACNo,
                amount = m.Amount,
                bankFeeOnlineCharge = m.BankFeeOnlineCharge,
                ait = m.AIT,
                aitChallanNo = m.AITChallanNo,
                aitInvoiceNo = m.AITInvoiceNo,
                aitChallanUpload = m.AITChallanUpload,
                remarks = m.Remarks,
                receivedby = m.Receivedby,
                chequeNo = m.ChequeNo,
                bankName = m.BankName,
                autoAllocate = m.AutoAllocate,
                invoices = ReadInvoices(m.SelectedInvoicesJson)
            };
            return AccountPosting.PostAsync(_db, PostProcedure, action, "PaymentJson", payment, new PostingUser(m.Luser, m.EmployeeId, m.CompanyCode, m.Lip, m.Lmac));
        }

        private static object ReadInvoices(string? json)
        {
            if (string.IsNullOrWhiteSpace(json)) return Array.Empty<object>();
            var items = JsonSerializer.Deserialize<List<PaymentReceiveInvoiceItem>>(json, new JsonSerializerOptions { PropertyNameCaseInsensitive = true }) ?? new();
            return items.Select(x => new { invoiceNo = x.InvoiceNo, amount = x.Amount });
        }
        #endregion

        #region JV view, Voucher Report and bill ledger
        public Task<OfrVoucherReportVM> GetVouchersAsync(IEnumerable<string> paymentIds, bool ledger = false) =>
            AccountPosting.ReportAsync(_db, AccountPosting.Payment, paymentIds, ledger);
        #endregion

        #region Read
        public async Task<PaymentReceiveEntrySetupViewModel?> GetByIdAsync(string code)
        {
            try
            {
                if (string.IsNullOrWhiteSpace(code))
                    return null;

                using var con = new SqlConnection(_connectionString);
                const string sql = @"
                    SELECT 
                        p.AutoID as Tc,
                        p.PaymentReceiveID,
                        p.PaymentReceiveDate,
                        p.MRNo,
                        p.MRDate,
                        p.CustomerID,
                        c.CustomerName,
                        c.CustomerAddress as BillingAddress,
                        p.AgainstBillList,
                        p.PaymentTypeID,
                        pt.PaymentType as PaymentTypeName,
                        p.PaymentModeCode,
                        pm.PaymentModeName,
                        p.DepositedACNo,
                        p.Amount,
                        p.BankFeeOnlineCharge,
                        p.AIT,
                        p.AITChallanNo,
                        p.AITInvoiceNo,
                        p.AITChallanUpload,
                        p.Remarks,
                        p.Receivedby,
                        FORMAT(p.LDate, 'dd/MM/yyyy') as CreationDate,
                        FORMAT(p.ModifyDate, 'dd/MM/yyyy') as LastUpdateDate,
                        p.LDate,
                        p.ModifyDate,
                        p.LUser,
                        p.LIP,
                        p.LMAC,
                        p.CompanyCode,
                        p.EmployeeID
                    FROM PaymentReceive p
                    LEFT OUTER JOIN Sales_Customer c ON p.CustomerID = c.CustomerID
                    LEFT OUTER JOIN Sales_Def_PaymentType pt ON p.PaymentTypeID = pt.PaymentTypeID
                    LEFT OUTER JOIN Sales_Def_PaymentMode pm ON p.PaymentModeCode = pm.PaymentModeID
                    WHERE p.PaymentReceiveID = @Code OR CAST(p.AutoID as nvarchar) = @Code";

                var model = await con.QueryFirstOrDefaultAsync<PaymentReceiveEntrySetupViewModel>(sql, new { Code = code });
                if (model != null)
                {
                    const string detailsSql = @"
                        SELECT InvoiceNo, Amount 
                        FROM PaymentReceiveDetails 
                        WHERE PaymentReceiveID = @ReceiveId";

                    var details = await con.QueryAsync<PaymentReceiveInvoiceItem>(detailsSql, new { ReceiveId = model.PaymentReceiveId });
                    model.InvoiceItems = details.ToList();
                }

                return model;
            }
            catch (Exception ex)
            {
                Console.WriteLine($"Error in GetByIdAsync: {ex.Message}");
                return null;
            }
        }

        public async Task<PaymentHistorySummaryViewModel?> GetPaymentHistorySummaryAsync(string customerCode)
        {
            try
            {
                if (string.IsNullOrWhiteSpace(customerCode))
                    return null;

                using var con = new SqlConnection(_connectionString);
                return await con.QueryFirstOrDefaultAsync<PaymentHistorySummaryViewModel>(
                    "Prc_Api_PaymentHistorySummery",
                    new { CustomerCode = customerCode },
                    commandType: CommandType.StoredProcedure
                );
            }
            catch (Exception ex)
            {
                Console.WriteLine($"Error in Prc_Api_PaymentHistorySummery: {ex.Message}");
                return null;
            }
        }

        public async Task<List<PaymentListItemViewModel>> GetPaymentListAsync(string customerCode, DateTime fromDate, DateTime toDate, int pageIndex = 1, int pageSize = 10)
        {
            try
            {
                if (string.IsNullOrWhiteSpace(customerCode))
                    return new List<PaymentListItemViewModel>();

                using var con = new SqlConnection(_connectionString);
                var list = await con.QueryAsync<PaymentListItemViewModel>(
                    "Prc_Api_PaymentList",
                    new
                    {
                        CustomerCode = customerCode,
                        FromDate = fromDate,
                        ToDate = toDate,
                        PageIndex = pageIndex,
                        PageSize = pageSize
                    },
                    commandType: CommandType.StoredProcedure
                );
                return list.ToList();
            }
            catch (Exception ex)
            {
                Console.WriteLine($"Error in Prc_Api_PaymentList: {ex.Message}");
                return new List<PaymentListItemViewModel>();
            }
        }
        #endregion

        #region Permissions
        public async Task<bool> PagePermissionAsync(string accessCode)
        {
            if (string.IsNullOrEmpty(accessCode)) return true;
            return await _accessCodeRepository.All()
                .AnyAsync(x => x.AccessCodeId == accessCode && (x.Title == "Payment Receive Entry" || x.Title == "Payment Receive" || x.MenuId == "079" || x.MenuId == "79" || x.Title.Contains("Payment Receive")) && x.TitleCheck);
        }

        public async Task<bool> SavePermissionAsync(string accessCode)
        {
            if (string.IsNullOrEmpty(accessCode)) return true;
            return await _accessCodeRepository.All()
                .AnyAsync(x => x.AccessCodeId == accessCode && (x.Title == "Payment Receive Entry" || x.Title == "Payment Receive" || x.MenuId == "079" || x.MenuId == "79" || x.Title.Contains("Payment Receive")) && x.CheckAdd);
        }

        public async Task<bool> UpdatePermissionAsync(string accessCode)
        {
            if (string.IsNullOrEmpty(accessCode)) return true;
            return await _accessCodeRepository.All()
                .AnyAsync(x => x.AccessCodeId == accessCode && (x.Title == "Payment Receive Entry" || x.Title == "Payment Receive" || x.MenuId == "079" || x.MenuId == "79" || x.Title.Contains("Payment Receive")) && x.CheckEdit);
        }

        public async Task<bool> DeletePermissionAsync(string accessCode)
        {
            if (string.IsNullOrEmpty(accessCode)) return true;
            return await _accessCodeRepository.All()
                .AnyAsync(x => x.AccessCodeId == accessCode && (x.Title == "Payment Receive Entry" || x.Title == "Payment Receive" || x.MenuId == "079" || x.MenuId == "79" || x.Title.Contains("Payment Receive")) && x.CheckDelete);
        }
        #endregion
    }
}
