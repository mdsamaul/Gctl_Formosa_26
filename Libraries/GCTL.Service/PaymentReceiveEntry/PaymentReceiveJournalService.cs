using GCTL.Core.ViewModels.Common;
using GCTL.Data.Models;
using Microsoft.EntityFrameworkCore;

namespace GCTL.Service.PaymentReceiveEntry
{
    public class PaymentReceiveJournalService : IPaymentReceiveJournalService
    {
        private const string CashInHandSubsidiaryCode = "10200400001";       // Cash In Hand
        private const string CashHoSubsidiaryCode = "10200400002";           // Cash Account - H/O
        private const string BankAccountSubsidiaryCode = "10200400003";      // Bank Account

        private readonly GCTL_ERP_DBContext _context;

        public PaymentReceiveJournalService(GCTL_ERP_DBContext context)
        {
            _context = context;
        }

        public async Task<string?> GetVoucherNoByPaymentReceiveIdAsync(string paymentReceiveId)
        {
            if (string.IsNullOrWhiteSpace(paymentReceiveId)) return null;

            return await _context.AccVoucherEntries.AsNoTracking()
                .Where(v => v.Reference == paymentReceiveId && v.IsActive != "0")
                .Select(v => v.VoucherNo)
                .FirstOrDefaultAsync();
        }

        public async Task<List<CommonSelectModel>> GetCashBankAccountsAsync(string? paymentModeCode)
        {
            string mode = paymentModeCode?.Trim() ?? "001";
            bool isCash = mode == "001" || mode.Equals("Cash", StringComparison.OrdinalIgnoreCase);

            if (isCash)
            {
                return await _context.AccGeneralLedgers
                    .AsNoTracking()
                    .Where(g => (g.SubsidiaryLedgerCodeNo == CashInHandSubsidiaryCode || g.SubsidiaryLedgerCodeNo == CashHoSubsidiaryCode)
                             && ((g.IsActive == "1" || g.IsActive == "Y" || g.IsActive == null)))
                    .OrderBy(g => g.GeneralLedgerCodeNo)
                    .Select(g => new CommonSelectModel
                    {
                        Code = g.GeneralLedgerCodeNo,
                        Name = $"{g.GeneralLedgerName} ({g.GeneralLedgerCodeNo})"
                    })
                    .ToListAsync();
            }
            else
            {
                var bankGLs = await _context.AccGeneralLedgers
                    .AsNoTracking()
                    .Where(g => g.SubsidiaryLedgerCodeNo == BankAccountSubsidiaryCode
                             && ((g.IsActive == "1" || g.IsActive == "Y" || g.IsActive == null)))
                    .OrderBy(g => g.GeneralLedgerCodeNo)
                    .ToListAsync();

                var coreBanks = await _context.CoreBankAccountInformations
                    .AsNoTracking()
                    .ToListAsync();

                var bankMasters = await _context.SalesDefBankInfos
                    .AsNoTracking()
                    .ToListAsync();

                var bankMasterDict = bankMasters
                    .Where(b => !string.IsNullOrWhiteSpace(b.BankId))
                    .GroupBy(b => b.BankId.Trim(), StringComparer.OrdinalIgnoreCase)
                    .ToDictionary(g => g.Key, g => g.First().BankName?.Trim() ?? string.Empty, StringComparer.OrdinalIgnoreCase);

                var list = new List<CommonSelectModel>();
                foreach (var b in bankGLs)
                {
                    var matchCore = coreBanks.FirstOrDefault(x =>
                        string.Equals(x.AccountNo?.Trim(), b.GeneralLedgerName?.Trim(), StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(x.AccInfoId?.Trim(), b.GeneralLedgerName?.Trim(), StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(x.AccountNo?.Trim(), b.GeneralLedgerCodeNo?.Trim(), StringComparison.OrdinalIgnoreCase));

                    string displayName;
                    if (matchCore != null)
                    {
                        string bankNamePrefix = (!string.IsNullOrWhiteSpace(matchCore.BankId) && bankMasterDict.TryGetValue(matchCore.BankId.Trim(), out var bName) && !string.IsNullOrWhiteSpace(bName))
                            ? $"{bName} - "
                            : "";
                        displayName = $"{bankNamePrefix}{matchCore.AccountName} ({matchCore.AccountNo}) - {b.GeneralLedgerCodeNo}";
                    }
                    else
                    {
                        displayName = $"{b.GeneralLedgerName} ({b.GeneralLedgerCodeNo})";
                    }

                    list.Add(new CommonSelectModel
                    {
                        Code = b.GeneralLedgerCodeNo,
                        Name = displayName
                    });
                }
                return list;
            }
        }
    }
}
