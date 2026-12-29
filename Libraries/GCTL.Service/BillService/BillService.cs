using System.Data;
using Dapper;
using GCTL.Core.Data;
using GCTL.Core.DataTables;
using GCTL.Core.ViewModels;
using GCTL.Core.ViewModels.Accounts;
using GCTL.Core.ViewModels.ClearAndF.BillEntry;
using GCTL.Core.ViewModels.ClearAndF.Update;
using GCTL.Core.ViewModels.OFRSection.OFRShared;
using GCTL.Data.Models;
using GCTL.Service.Finance.AccountPosting;
using Microsoft.EntityFrameworkCore;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;

using System.Globalization;

namespace GCTL.Service.BillService
{
    public class BillService : IBillService
    {
        private const string GridProcedure = "dbo.usp_JobBill_GetGrid";
        private const string PostProcedure = "dbo.usp_JobBill_SaveAndPost";

        private readonly IRepository<GCTL.Data.Models.SepDocumentation> _sepDocumentationRepository;
        private readonly IRepository<CfBillEntry> _billEntryRepository;
        private readonly IRepository<CfDefExpenseType> _shipmentModeRepository;
        private readonly IRepository<SalesCustomer> _customerRepository;
        private readonly IRepository<CfOperationalFundRequisitionDetail> _ofrdRepository;
        private readonly IRepository<CfDefExpenseHead> _expHeadRepository;
        private readonly IRepository<GCTL.Data.Models.CoreServiceType> _stRepository;
        private readonly IRepository<CustomerWiseCostingDetailsEntry> _cwcdeRepository;
        private readonly IRepository<CustomerWiseCostingEntry> _cwcRepository;
        private readonly IRepository<CustomerHandilingCharge> _cRepository;
        private readonly IRepository<CfBillEntryDetail> _billDetailRepository;
        private readonly IRepository<CfBillEntryDetailsChchead> _billChcRepository;
        private readonly IDbConnection _db;
        private readonly IRepository<RmgProdDefUnitType>? _unitRepository;
        private readonly IRepository<SalesDefPortName>? _portNameRepository;
        private readonly IRepository<CaDefCurrency>? _currencyRepository;

        public BillService(
            IRepository<GCTL.Data.Models.SepDocumentation> sepDocumentationRepository,
            IRepository<CfBillEntry> billEntryRepository,
            IRepository<CfDefExpenseType> shipmentModeRepository,
            IRepository<SalesCustomer> customerRepository,
            IRepository<CfOperationalFundRequisitionDetail> ofrdRepository,
            IRepository<CfDefExpenseHead> expHeadRepository,
            IRepository<GCTL.Data.Models.CoreServiceType> stRepository,
            IRepository<CustomerWiseCostingDetailsEntry> cwcdeRepository,
            IRepository<CustomerWiseCostingEntry> cwcRepository,
            IRepository<CustomerHandilingCharge> cRepository,
            IRepository<CfBillEntryDetail> billDetailRepository,
            IRepository<CfBillEntryDetailsChchead> billChcRepository,
            IDbConnection db,
            IRepository<RmgProdDefUnitType>? unitRepository = null,
            IRepository<SalesDefPortName>? portNameRepository = null,
            IRepository<CaDefCurrency>? currencyRepository = null,
            IRepository<AccVoucherInvoicePaymentReceived>? voucherPaymentRepo = null)
        {
            _sepDocumentationRepository = sepDocumentationRepository;
            _billEntryRepository = billEntryRepository;
            _shipmentModeRepository = shipmentModeRepository;
            _customerRepository = customerRepository;
            _ofrdRepository = ofrdRepository;
            _expHeadRepository = expHeadRepository;
            _stRepository = stRepository;
            _cwcdeRepository = cwcdeRepository;
            _cwcRepository = cwcRepository;
            _cRepository = cRepository;
            _billDetailRepository = billDetailRepository;
            _billChcRepository = billChcRepository;
            _db = db;
            _unitRepository = unitRepository;
            _portNameRepository = portNameRepository;
            _currencyRepository = currencyRepository;
        }

        #region Grids (usp_JobBill_GetGrid)
        public Task<PaginationResponse<JobDto>> GetBillPagedAsync(PaginationRequest request, string? customerName, string? shipmentMode, string? dateFrom, string? dateTo)
        {
            var parameters = new DynamicParameters(new
            {
                Grid = "JOBS",
                CustomerId = customerName,
                ModeId = shipmentMode,
                DateFrom = AccountPosting.ParseDate(dateFrom),
                DateTo = AccountPosting.ParseDate(dateTo)
            });
            return AccountPosting.PageAsync<JobDto>(_db, GridProcedure, request, parameters);
        }

        public Task<PaginationResponse<BillHistoryDto>> GetBillHistoryPagedAsync(PaginationRequest request) =>
            AccountPosting.PageAsync<BillHistoryDto>(_db, GridProcedure, request, new DynamicParameters(new { Grid = "BILLS" }));
        #endregion

        public async Task<BillEntryJobVM> GetJobDetailAsync(decimal id)
        {
            var job = await _sepDocumentationRepository.All().AsNoTracking()
                .Where(j => j.Tc == id)
                .Select(h => new
                {
                    h.Tc,
                    h.JobNo,
                    h.ExpenseTypeId,
                    h.IsCustomJobNo,
                    h.Date,
                    h.CustomerId,
                    h.DeliveryLocationCode,
                    h.PortId,
                    h.DocReceivedDate,
                    h.ExpNo,
                    h.ExpDate,
                    h.Lcvalue,
                    h.Ipno,
                    h.Ipdate,
                    h.ImporterId,
                    h.InvoiceNo,
                    h.InvoiceDate,
                    h.InvoiceValue,
                    h.InvoiceCurrencyId,
                    h.Beno,
                    h.Bedate,
                    h.Bldate,
                    h.ContainerNo,
                    h.ContainerSize,
                    h.Lcano,
                    h.Dischargedate,
                    h.MaterialDescription,
                    h.Quntity1,
                    h.Unit1,
                    h.Quntity2,
                    h.Unit2,
                    h.NameOfFreightForwarder,
                    h.VesselRottNo,
                    h.Remarks,
                    h.Ldate,
                    h.ModifyDate,
                    h.BillNo,
                    h.CustomerAddress,
                    h.Lcno,
                    h.Lcdate,
                    h.CurrencyId,
                    h.Bdtrate,
                    h.ConsoleNo,
                    h.MinimumAgencyCom,
                    h.CommOnInvoiceValue,
                    h.AssessableRate,
                    h.AssessableValue,
                    h.UndertakingNo,
                    h.Ata,
                    h.Shiparriveddate,
                    h.Hawb,
                    h.PackingQuantity,
                    h.PackingUnitType,
                    h.Eta,
                    h.DateOfClearence,
                    h.UnStuffingLocationDate,
                    h.PlaceOfLoadingId,
                    h.Etddate,
                    h.ShedYardId,
                    h.FreightCharge
                })
                .FirstOrDefaultAsync();

            if (job == null)
                throw new Exception("Job not found");

            var existingBill = await _billEntryRepository.All().AsNoTracking()
                .Where(b => b.JobNo == job.JobNo)
                .OrderByDescending(b => b.Tc)
                .FirstOrDefaultAsync();

            decimal agComm;
            decimal onInvVal;
            if (existingBill != null)
            {
                agComm = existingBill.MinimumAgencyCommission ?? 0m;
                onInvVal = existingBill.OnInvoiceValue ?? 0m;
            }
            else
            {
                var trimmedCustomerId = (job.CustomerId ?? string.Empty).Trim();
                var approvalRate = !string.IsNullOrEmpty(trimmedCustomerId)
                    ? await _cwcRepository.All().AsNoTracking()
                        .Where(c => c.CustomerId == job.CustomerId || c.CustomerId == trimmedCustomerId)
                        .OrderByDescending(c => c.Tc)
                        .FirstOrDefaultAsync()
                    : null;

                agComm = approvalRate?.MinimumAgencyCommission ?? 0m;
                onInvVal = approvalRate?.OnInvoiceValue ?? 0m;
            }

            var invBdtTotal = existingBill?.AssessableValue
                ?? job.AssessableValue
                ?? ((existingBill?.InvoiceValue ?? job.InvoiceValue ?? 0m) * (existingBill?.AssessableRate ?? job.AssessableRate ?? 0m));

            var onInvAmount = Math.Round((invBdtTotal * onInvVal) / 100m, 0, MidpointRounding.AwayFromZero);
            var agencyCommissionAmount = Math.Max(agComm, onInvAmount);

            return new BillEntryJobVM
            {
                AgComm = agComm,
                Amount = agencyCommissionAmount,
                BdtRate = job.Bdtrate,
                BdtTotal = (existingBill?.Lcvalue ?? job.Lcvalue ?? 0m) * (job.Bdtrate ?? 0m),
                BeDate = job.Bedate.HasValue ? job.Bedate.Value.ToString("yyyy-MM-dd") : string.Empty,
                BeNo = job.Beno ?? string.Empty,
                BillDate = existingBill?.BillDate.HasValue == true ? existingBill.BillDate.Value.ToString("yyyy-MM-dd") : string.Empty,
                BillNo = existingBill != null ? (existingBill.BillNo ?? job.JobNo ?? string.Empty) : (job.JobNo ?? string.Empty),
                BlDate = job.Bldate.HasValue ? job.Bldate.Value.ToString("yyyy-MM-dd") : string.Empty,
                BlNo = job.BillNo ?? string.Empty,
                ConsoleNo = job.ConsoleNo ?? string.Empty,
                ContainerNo = job.ContainerNo ?? string.Empty,
                ContainerSize = job.ContainerSize ?? string.Empty,
                CreatedAt = job.Ldate,
                CustomerAddress = job.CustomerAddress ?? string.Empty,
                CustomerDeliveryAddress = job.DeliveryLocationCode ?? string.Empty,
                CustomerId = job.CustomerId,
                CustomerName = job.CustomerId ?? string.Empty,
                DestinationId = string.Empty,
                DischargeDate = job.Dischargedate.HasValue ? job.Dischargedate.Value.ToString("yyyy-MM-dd") : string.Empty,
                DocReceivedDate = job.DocReceivedDate.HasValue ? job.DocReceivedDate.Value.ToString("yyyy-MM-dd") : string.Empty,
                DocsReceivedDate = job.DocReceivedDate.HasValue ? job.DocReceivedDate.Value.ToString("yyyy-MM-dd") : string.Empty,
                ExpDate = job.ExpDate.HasValue ? job.ExpDate.Value.ToString("yyyy-MM-dd") : string.Empty,
                ForwarderId = job.NameOfFreightForwarder,
                HeadId = string.Empty,
                Id = (int)job.Tc,
                ImporterId = job.ImporterId,
                InvoiceDate = job.InvoiceDate.HasValue ? job.InvoiceDate.Value.ToString("yyyy-MM-dd") : string.Empty,
                InvoiceNo = job.InvoiceNo ?? string.Empty,
                InvoiceValue = existingBill?.InvoiceValue ?? job.InvoiceValue,
                InvValCurrencyId = !string.IsNullOrEmpty(existingBill?.InvoiceCurrencyId) ? existingBill.InvoiceCurrencyId : (job.InvoiceCurrencyId ?? string.Empty),
                IpDate = job.Ipdate.HasValue ? job.Ipdate.Value.ToString("yyyy-MM-dd") : string.Empty,
                IpEpNo = job.Ipno ?? string.Empty,
                IsCustomJobNo = job.IsCustomJobNo ?? string.Empty,
                JobDate = job.Date.HasValue ? job.Date.Value.ToString("yyyy-MM-dd") : string.Empty,
                JobNo = job.JobNo ?? string.Empty,
                LcaNo = job.Lcano ?? string.Empty,
                LcDate = job.Lcdate.HasValue ? job.Lcdate.Value.ToString("yyyy-MM-dd") : string.Empty,
                LcExpNo = job.ExpNo ?? string.Empty,
                LcNo = job.Lcno ?? string.Empty,
                LcValCurrencyId = !string.IsNullOrEmpty(existingBill?.LcurrencyId) ? existingBill.LcurrencyId : (job.CurrencyId ?? string.Empty),
                LcValue = existingBill?.Lcvalue ?? job.Lcvalue,
                MaterialDescription = job.MaterialDescription ?? string.Empty,
                OnInvVal = onInvVal,
                PortId = job.PortId,
                Quantity = job.Quntity1,
                QuantityUnitId = job.Unit1,
                Remarks = job.Remarks ?? string.Empty,
                ShipmentMode = job.ExpenseTypeId ?? string.Empty,
                ShipmentModeId = job.ExpenseTypeId,
                UpdatedAt = job.ModifyDate ?? job.Ldate,
                VesselRottNo = job.VesselRottNo ?? string.Empty,
                Weight = job.Quntity2,
                WeightUnitId = job.Unit2,

                InvBdtRate = existingBill?.AssessableRate ?? job.AssessableRate,
                InvBdtTotal = invBdtTotal,
                NoTransport = null,
                DemarageDay = null,
                UndertakingNo = job.UndertakingNo,
                ArrivalDate = job.Ata.HasValue ? job.Ata.Value.ToString("yyyy-MM-dd") : (job.Shiparriveddate.HasValue ? job.Shiparriveddate.Value.ToString("yyyy-MM-dd") : string.Empty),
                EfrNo = string.Empty,
                EfrDate = string.Empty,
                RotNo = job.VesselRottNo ?? string.Empty,
                Hawb = job.Hawb ?? string.Empty,
                PackQty = job.PackingQuantity,
                PackQtyUnitId = job.PackingUnitType ?? string.Empty,
                EtaDeliveryDate = job.Eta.HasValue ? job.Eta.Value.ToString("yyyy-MM-dd") : string.Empty,
                ActualDeliveryDate = job.DateOfClearence.HasValue ? job.DateOfClearence.Value.ToString("yyyy-MM-dd") : (job.Ata.HasValue ? job.Ata.Value.ToString("yyyy-MM-dd") : string.Empty),
                UnstuffingDate = job.UnStuffingLocationDate.HasValue ? job.UnStuffingLocationDate.Value.ToString("yyyy-MM-dd") : string.Empty,
                PlaceOfLoadingId = job.PlaceOfLoadingId ?? string.Empty,
                EtdDate = job.Etddate.HasValue ? job.Etddate.Value.ToString("yyyy-MM-dd") : string.Empty,
                ShedYardId = job.ShedYardId ?? string.Empty,
                FreightChargeId = job.FreightCharge ?? string.Empty
            };
        }

        public async Task<List<ExpenseDetailDto>> GetExpenseDetailsAsync(decimal id, string? billNo = null)
        {
            GCTL.Data.Models.SepDocumentation? job = null;
            if (id > 0)
            {
                job = await _sepDocumentationRepository.All().AsNoTracking()
                    .FirstOrDefaultAsync(e => e.Tc == id);
            }

            if (job == null && !string.IsNullOrWhiteSpace(billNo))
            {
                var bill = await _billEntryRepository.All().AsNoTracking()
                    .FirstOrDefaultAsync(b => b.BillNo == billNo);
                if (bill != null && !string.IsNullOrWhiteSpace(bill.JobNo))
                {
                    job = await _sepDocumentationRepository.All().AsNoTracking()
                        .FirstOrDefaultAsync(e => e.JobNo == bill.JobNo);
                }
            }

            if (job == null || string.IsNullOrEmpty(job.JobNo))
            {
                if (!string.IsNullOrWhiteSpace(billNo))
                {
                    var savedDetailsOnly = await _billDetailRepository.All().AsNoTracking()
                        .Where(d => d.BillNo == billNo)
                        .ToListAsync();

                    if (savedDetailsOnly.Any())
                    {
                        var expHeadDict = await _expHeadRepository.All().AsNoTracking()
                            .ToDictionaryAsync(h => h.ExpenseHeadId, h => h);
                        var stDict = await _stRepository.All().AsNoTracking()
                            .ToDictionaryAsync(s => s.ServiceTypeId, s => s.ServiceTypeName);

                        int seq = 1;
                        return savedDetailsOnly.Select(d =>
                        {
                            expHeadDict.TryGetValue(d.ExpenseHeadId ?? string.Empty, out var eh);
                            string stName = string.Empty;
                            if (eh != null && !string.IsNullOrEmpty(eh.ServiceTypeId))
                            {
                                stDict.TryGetValue(eh.ServiceTypeId, out stName);
                            }
                            return new ExpenseDetailDto
                            {
                                ExpenseHeadId = d.ExpenseHeadId,
                                SerialNo = eh?.SerialNo ?? (seq++).ToString(),
                                Head = d.BillHead ?? eh?.ExpenseHead ?? string.Empty,
                                IsRec = eh != null ? (eh.IsReceiptable == "Y" ? "Yes" : eh.IsReceiptable == "N" ? "No" : string.Empty) : string.Empty,
                                ServiceType = stName,
                                ConfirmAmt = d.ActualAmount ?? 0m,
                                BillAmt = d.ExpenseBillAmount ?? d.ActualAmount ?? 0m,
                                Include = true
                            };
                        }).ToList();
                    }
                }

                return new List<ExpenseDetailDto>();
            }

            var query = from fr in _ofrdRepository.All().AsNoTracking()
                        where fr.JobNo == job.JobNo
                        join eh in _expHeadRepository.All().AsNoTracking()
                            on fr.ExpenseHeadId equals eh.ExpenseHeadId into expHeads
                        from eh in expHeads.DefaultIfEmpty()
                        join st in _stRepository.All().AsNoTracking()
                            on fr.ServiceTypeId equals st.ServiceTypeId into serviceTypes
                        from st in serviceTypes.DefaultIfEmpty()
                        select new
                        {
                            frServiceTypeId = fr.ServiceTypeId,
                            ehServiceTypeId = eh.ServiceTypeId,
                            frExpenseHeadId = fr.ExpenseHeadId,
                            ehExpenseHeadId = eh.ExpenseHeadId,
                            SerialNo = eh.SerialNo,
                            Head = eh.ExpenseHead,
                            IsReceiptable = eh.IsReceiptable,
                            ServiceType = st.ServiceTypeName,
                            ConfirmAmt = fr.ActualAmount,
                            BillAmt = fr.ActualAmount
                        };

            var rawOfrList = await query.ToListAsync();

            var ofrList = rawOfrList.Select(x => new
            {
                ServiceTypeId = x.frServiceTypeId ?? x.ehServiceTypeId ?? string.Empty,
                IsReceiptable = x.IsReceiptable ?? string.Empty,
                ExpenseHeadId = x.frExpenseHeadId ?? x.ehExpenseHeadId ?? string.Empty,
                SerialNo = x.SerialNo ?? string.Empty,
                Head = x.Head ?? string.Empty,
                IsRec = x.IsReceiptable == "Y" ? "Yes" : (x.IsReceiptable == "N" ? "No" : string.Empty),
                ServiceType = x.ServiceType ?? string.Empty,
                ConfirmAmt = x.ConfirmAmt,
                BillAmt = x.BillAmt
            }).ToList();

            if (!string.IsNullOrWhiteSpace(billNo))
            {
                var savedDetails = await _billDetailRepository.All().AsNoTracking()
                    .Where(d => d.BillNo == billNo)
                    .ToListAsync();

                var savedDict = savedDetails
                    .Where(d => !string.IsNullOrEmpty(d.ExpenseHeadId))
                    .GroupBy(d => d.ExpenseHeadId)
                    .ToDictionary(g => g.Key!, g => g.First());

                var handledHeadIds = new HashSet<string>();
                var result = new List<ExpenseDetailDto>();

                foreach (var item in ofrList)
                {
                    CfBillEntryDetail? savedItem = null;
                    bool isPresentInBill = !string.IsNullOrEmpty(item.ExpenseHeadId) && savedDict.TryGetValue(item.ExpenseHeadId, out savedItem);
                    if (isPresentInBill)
                    {
                        handledHeadIds.Add(item.ExpenseHeadId!);
                    }

                    result.Add(new ExpenseDetailDto
                    {
                        ExpenseHeadId = item.ExpenseHeadId,
                        SerialNo = item.SerialNo,
                        Head = item.Head,
                        IsRec = item.IsRec,
                        ServiceType = item.ServiceType,
                        ConfirmAmt = item.ConfirmAmt ?? 0.00m,
                        BillAmt = isPresentInBill && savedItem != null ? (savedItem.ExpenseBillAmount ?? savedItem.ActualAmount ?? item.BillAmt ?? 0m) : (item.ConfirmAmt ?? 0m),
                        Include = isPresentInBill
                    });
                }

                foreach (var saved in savedDetails)
                {
                    if (!string.IsNullOrEmpty(saved.ExpenseHeadId) && handledHeadIds.Contains(saved.ExpenseHeadId))
                        continue;

                    result.Add(new ExpenseDetailDto
                    {
                        ExpenseHeadId = saved.ExpenseHeadId,
                        SerialNo = string.Empty,
                        Head = saved.BillHead ?? string.Empty,
                        IsRec = string.Empty,
                        ServiceType = string.Empty,
                        ConfirmAmt = saved.ActualAmount ?? 0m,
                        BillAmt = saved.ExpenseBillAmount ?? saved.ActualAmount ?? 0m,
                        Include = true
                    });
                }

                return result
                    .OrderBy(x => x.ServiceType ?? string.Empty)
                    .ThenBy(x => x.IsRec == "Yes" ? 0 : (x.IsRec == "No" ? 1 : 2))
                    .ThenBy(x => int.TryParse(x.SerialNo, out int s) ? s : int.MaxValue)
                    .ThenBy(x => x.SerialNo ?? string.Empty)
                    .ToList();
            }

            return ofrList
                .OrderBy(x => x.ServiceType ?? string.Empty)
                .ThenBy(x => x.IsRec == "Yes" ? 0 : (x.IsRec == "No" ? 1 : 2))
                .ThenBy(x => int.TryParse(x.SerialNo, out int s) ? s : int.MaxValue)
                .ThenBy(x => x.SerialNo ?? string.Empty)
                .Select(x => new ExpenseDetailDto
                {
                    ExpenseHeadId = x.ExpenseHeadId,
                    SerialNo = x.SerialNo,
                    Head = x.Head,
                    IsRec = x.IsRec,
                    ServiceType = x.ServiceType,
                    ConfirmAmt = x.ConfirmAmt ?? 0.00m,
                    BillAmt = x.BillAmt,
                    Include = false
                })
                .ToList();
        }

        public async Task<List<ChargeTableItemDto>> GetChargeTableDataAsync(decimal id, string? billNo = null, string? customerId = null, string? shipmentModeId = null)
        {
            GCTL.Data.Models.SepDocumentation? job = null;
            if (id > 0)
            {
                job = await _sepDocumentationRepository.All().AsNoTracking()
                    .FirstOrDefaultAsync(e => e.Tc == id);
            }

            CfBillEntry? bill = null;
            if (!string.IsNullOrWhiteSpace(billNo))
            {
                bill = await _billEntryRepository.All().AsNoTracking()
                    .FirstOrDefaultAsync(b => b.BillNo == billNo);
            }

            if (job == null && bill != null && !string.IsNullOrWhiteSpace(bill.JobNo))
            {
                job = await _sepDocumentationRepository.All().AsNoTracking()
                    .FirstOrDefaultAsync(e => e.JobNo == bill.JobNo);
            }

            string targetCustomerId = (!string.IsNullOrWhiteSpace(customerId) ? customerId : (bill?.CustomerId ?? job?.CustomerId ?? string.Empty)).Trim();
            string targetExpenseTypeId = (!string.IsNullOrWhiteSpace(shipmentModeId) ? shipmentModeId : (bill?.ExpenseTypeId ?? job?.ExpenseTypeId ?? string.Empty)).Trim();

            var query = from cwde in _cwcdeRepository.All().AsNoTracking()
                        where (cwde.CustomerId == targetCustomerId || (cwde.CustomerId != null && cwde.CustomerId.Trim() == targetCustomerId)) &&
                              (cwde.ExpenseTypeId == targetExpenseTypeId || (cwde.ExpenseTypeId != null && cwde.ExpenseTypeId.Trim() == targetExpenseTypeId))
                        join chc in _cRepository.All().AsNoTracking()
                            on cwde.Chcid equals chc.Chcid into gj
                        from subChc in gj.DefaultIfEmpty()
                        select new
                        {
                            CwdeChcid = cwde.Chcid,
                            ChcId = subChc.Chcid,
                            ExpenseTypeId = subChc.ExpenseTypeId,
                            CwdeExpenseTypeId = cwde.ExpenseTypeId,
                            IsReceiptable = subChc.IsReceiptable,
                            SerialNo = subChc.SerialNo,
                            Chc = subChc.Chchead,
                            Description = subChc.ChcheadDescription,
                            BillAmt = cwde.BillAmount,
                            Tc = cwde.Tc
                        };

            var rawList = await query.ToListAsync();

            var baseList = rawList.Select(x => new
            {
                Chcid = x.CwdeChcid ?? x.ChcId ?? string.Empty,
                ExpenseTypeId = x.ExpenseTypeId ?? x.CwdeExpenseTypeId ?? string.Empty,
                IsRec = x.IsReceiptable == "Y" ? "Yes" : (x.IsReceiptable == "N" ? "No" : string.Empty),
                SerialNo = x.SerialNo ?? string.Empty,
                Chc = x.Chc ?? string.Empty,
                Description = x.Description ?? string.Empty,
                BillAmt = x.BillAmt,
                Tc = x.Tc
            }).ToList();

            if (!string.IsNullOrWhiteSpace(billNo))
            {
                var savedChcs = await _billChcRepository.All().AsNoTracking()
                    .Where(c => c.BillNo == billNo)
                    .ToListAsync();

                var savedDict = savedChcs
                    .Where(c => !string.IsNullOrEmpty(c.Chcid))
                    .GroupBy(c => c.Chcid)
                    .ToDictionary(g => g.Key, g => g.First());

                var handledChcIds = new HashSet<string>();
                var result = new List<ChargeTableItemDto>();

                foreach (var item in baseList)
                {
                    ChargeTableItemDto? savedItemDto = null;
                    CfBillEntryDetailsChchead? savedItem = null;
                    bool isPresentInBill = !string.IsNullOrEmpty(item.Chcid) && savedDict.TryGetValue(item.Chcid, out savedItem);
                    if (isPresentInBill)
                    {
                        handledChcIds.Add(item.Chcid!);
                    }

                    result.Add(new ChargeTableItemDto
                    {
                        Chcid = item.Chcid,
                        SerialNo = item.SerialNo,
                        IsRec = item.IsRec,
                        Chc = item.Chc,
                        Description = isPresentInBill && savedItem != null && !string.IsNullOrEmpty(savedItem.ChcheadDescription) ? savedItem.ChcheadDescription : item.Description,
                        BillAmt = isPresentInBill && savedItem != null ? (savedItem.BillAmount ?? item.BillAmt) : item.BillAmt,
                        Tc = isPresentInBill && savedItem != null ? savedItem.Tc : item.Tc,
                        Include = isPresentInBill
                    });
                }

                int extraSeq = 1;
                foreach (var saved in savedChcs)
                {
                    if (!string.IsNullOrEmpty(saved.Chcid) && handledChcIds.Contains(saved.Chcid))
                        continue;

                    result.Add(new ChargeTableItemDto
                    {
                        Chcid = saved.Chcid,
                        SerialNo = (extraSeq++).ToString(),
                        IsRec = saved.IsReceiptable == "Y" ? "Yes" : (saved.IsReceiptable == "N" ? "No" : (saved.IsReceiptable ?? string.Empty)),
                        Chc = saved.BillHead ?? string.Empty,
                        Description = saved.ChcheadDescription ?? string.Empty,
                        BillAmt = saved.BillAmount,
                        Tc = saved.Tc,
                        Include = true
                    });
                }

                return result
                    .OrderBy(x => x.IsRec == "Yes" ? 0 : (x.IsRec == "No" ? 1 : 2))
                    .ThenBy(x => int.TryParse(x.SerialNo, out int s) ? s : int.MaxValue)
                    .ThenBy(x => x.SerialNo ?? string.Empty)
                    .ToList();
            }

            return baseList
                .OrderBy(x => x.IsRec == "Yes" ? 0 : (x.IsRec == "No" ? 1 : 2))
                .ThenBy(x => int.TryParse(x.SerialNo, out int s) ? s : int.MaxValue)
                .ThenBy(x => x.SerialNo ?? string.Empty)
                .Select(x => new ChargeTableItemDto
                {
                    Chcid = x.Chcid,
                    SerialNo = x.SerialNo,
                    IsRec = x.IsRec,
                    Chc = x.Chc,
                    Description = x.Description,
                    BillAmt = x.BillAmt,
                    Tc = x.Tc,
                    Include = false
                })
                .ToList();
        }

        public async Task<CommonReturnViewModel> AddCostAsync(AddCostRequestDto request, UserInfoViewModel? userInfo)
        {
            await _cwcRepository.BeginTransactionAsync();

            try
            {
                // Find CHCID from headId (CustomerHandilingCharge.Tc)
                var head = await _cRepository.All()
                    .Where(e => e.Tc == request.HeadId)
                    .Select(e => e.Chcid)
                    .FirstOrDefaultAsync();

                // Find job info from SepDocumentation
                var sep = await _sepDocumentationRepository.All()
                    .Where(e => e.Tc == request.Tc)
                    .Select(e => new
                    {
                        tc = e.Tc,
                        jobNo = e.JobNo,
                        customerId = e.CustomerId,
                        expenseType = e.ExpenseTypeId
                    })
                    .FirstOrDefaultAsync();

                if (sep == null)
                {
                    await _cwcRepository.RollbackTransactionAsync();
                    return new CommonReturnViewModel { Success = false, Message = "Job not found" };
                }

                var now = DateTime.Now;
                string username = userInfo?.Username ?? "System";
                string empId = !string.IsNullOrEmpty(userInfo?.EmployeeId) ? userInfo.EmployeeId : username;
                string companyCode = !string.IsNullOrEmpty(userInfo?.CompanyCode) ? userInfo.CompanyCode : "GCTL";
                string ip = userInfo?.IPAddress ?? string.Empty;
                string mac = userInfo?.MacAddress ?? string.Empty;

                var lastEntry = await _cwcdeRepository.All().OrderByDescending(x => x.Tc).FirstOrDefaultAsync();
                var lastEntry11 = await _cwcRepository.All().OrderByDescending(x => x.Tc).FirstOrDefaultAsync();

                string nextDetailsId = "0001";
                if (lastEntry != null && int.TryParse(lastEntry.CostingDetailsId, out int parsedDetailsId))
                {
                    nextDetailsId = (parsedDetailsId + 1).ToString("D4");
                }

                string nextCostingId = "0001";
                if (lastEntry11 != null && int.TryParse(lastEntry11.CostingId, out int parsedCostingId))
                {
                    nextCostingId = (parsedCostingId + 1).ToString("D4");
                }

                string effectiveCustomerId = !string.IsNullOrWhiteSpace(request.CustomerId) ? request.CustomerId.Trim() : (sep.customerId ?? string.Empty).Trim();
                string effectiveExpenseType = !string.IsNullOrWhiteSpace(request.ExpenseTypeId) ? request.ExpenseTypeId.Trim() : (sep.expenseType ?? string.Empty).Trim();

                var entry1 = new CustomerWiseCostingEntry
                {
                    CostingId = nextCostingId,
                    CustomerId = effectiveCustomerId,
                    ExpenseTypeId = effectiveExpenseType,
                    CompanyCode = companyCode,
                    EmployeeId = empId,
                    Luser = username,
                    Ldate = now,
                    Lip = ip,
                    Lmac = mac
                };

                await _cwcRepository.AddAsync(entry1);

                var entry = new CustomerWiseCostingDetailsEntry
                {
                    CostingDetailsId = nextDetailsId,
                    BillAmount = request.Cost,
                    CostingId = entry1.CostingId,
                    CustomerId = effectiveCustomerId,
                    Chcid = head ?? string.Empty,
                    CompanyCode = companyCode,
                    ExpenseTypeId = effectiveExpenseType,
                    EmployeeId = empId,
                    Luser = username,
                    Ldate = now,
                    Lip = ip,
                    Lmac = mac
                };

                await _cwcdeRepository.AddAsync(entry);
                await _cwcRepository.CommitTransactionAsync();

                return new CommonReturnViewModel
                {
                    Success = true,
                    Message = "Cost added successfully",
                    Data = sep.tc
                };
            }
            catch (Exception ex)
            {
                await _cwcRepository.RollbackTransactionAsync();
                return new CommonReturnViewModel
                {
                    Success = false,
                    Message = ex.Message
                };
            }
        }

        public async Task<CommonReturnViewModel> DeleteChargeAsync(decimal tc, UserInfoViewModel? userInfo)
        {
            var result = await _cwcdeRepository.DeleteWithAuditAsync(
                ids: new List<string> { tc.ToString() },
                keyColumnName: "Tc");

            return new CommonReturnViewModel
            {
                Success = result.Success,
                Message = result.Message
            };
        }

        public async Task<BillEntryJobVM?> GetBillDetailAsync(string billNo)
        {
            if (string.IsNullOrWhiteSpace(billNo))
                return null;

            var bill = await _billEntryRepository.All().AsNoTracking()
                .FirstOrDefaultAsync(b => b.BillNo == billNo);

            if (bill == null)
                return null;

            GCTL.Data.Models.SepDocumentation? doc = null;
            if (!string.IsNullOrEmpty(bill.JobNo))
            {
                doc = await _sepDocumentationRepository.All().AsNoTracking()
                    .FirstOrDefaultAsync(d => d.JobNo == bill.JobNo);
            }

            var billAgComm = bill.MinimumAgencyCommission ?? 0m;
            var billOnInvVal = bill.OnInvoiceValue ?? 0m;
            var billInvBdtTotal = bill.AssessableValue ?? doc?.AssessableValue ?? ((bill.InvoiceValue ?? doc?.InvoiceValue ?? 0m) * (bill.AssessableRate ?? doc?.AssessableRate ?? 0m));
            var billAgencyAmount = Math.Max(billAgComm, Math.Round((billInvBdtTotal * billOnInvVal) / 100m, 0, MidpointRounding.AwayFromZero));

            return new BillEntryJobVM
            {
                Id = (int)(doc?.Tc ?? bill.Tc),
                BillNo = bill.BillNo ?? string.Empty,
                BillDate = bill.BillDate.HasValue ? bill.BillDate.Value.ToString("yyyy-MM-dd") : string.Empty,
                JobNo = bill.JobNo ?? (doc?.JobNo ?? string.Empty),
                JobDate = doc?.Date.HasValue == true ? doc.Date.Value.ToString("yyyy-MM-dd") : string.Empty,
                ShipmentMode = bill.ExpenseTypeId ?? (doc?.ExpenseTypeId ?? string.Empty),
                ShipmentModeId = bill.ExpenseTypeId ?? doc?.ExpenseTypeId,
                IsCustomJobNo = doc?.IsCustomJobNo ?? string.Empty,
                CustomerId = bill.CustomerId ?? doc?.CustomerId,
                CustomerName = bill.CustomerId ?? (doc?.CustomerId ?? string.Empty),
                CustomerAddress = bill.Address ?? (doc?.CustomerAddress ?? string.Empty),
                CustomerDeliveryAddress = doc?.DeliveryLocationCode ?? string.Empty,
                PortId = doc?.PortId,
                DocReceivedDate = bill.DocRecvDate.HasValue ? bill.DocRecvDate.Value.ToString("yyyy-MM-dd") : (doc?.DocReceivedDate.HasValue == true ? doc.DocReceivedDate.Value.ToString("yyyy-MM-dd") : string.Empty),
                DocsReceivedDate = bill.DocRecvDate.HasValue ? bill.DocRecvDate.Value.ToString("yyyy-MM-dd") : (doc?.DocReceivedDate.HasValue == true ? doc.DocReceivedDate.Value.ToString("yyyy-MM-dd") : string.Empty),
                ExpDate = doc?.ExpDate.HasValue == true ? doc.ExpDate.Value.ToString("yyyy-MM-dd") : string.Empty,
                LcExpNo = doc?.ExpNo ?? string.Empty,
                LcNo = doc?.Lcno ?? string.Empty,
                LcDate = doc?.Lcdate.HasValue == true ? doc.Lcdate.Value.ToString("yyyy-MM-dd") : string.Empty,
                LcValCurrencyId = bill.LcurrencyId ?? (doc?.CurrencyId ?? string.Empty),
                LcValue = bill.Lcvalue ?? doc?.Lcvalue,
                BdtRate = doc?.Bdtrate,
                BdtTotal = ((bill.Lcvalue ?? doc?.Lcvalue) ?? 0m) * (doc?.Bdtrate ?? 0m),
                IpEpNo = bill.Ipno ?? (doc?.Ipno ?? string.Empty),
                IpDate = bill.Ipdate.HasValue ? bill.Ipdate.Value.ToString("yyyy-MM-dd") : (doc?.Ipdate.HasValue == true ? doc.Ipdate.Value.ToString("yyyy-MM-dd") : string.Empty),
                ImporterId = doc?.ImporterId,
                InvoiceNo = bill.Invno ?? (doc?.InvoiceNo ?? string.Empty),
                InvoiceDate = bill.Invdate.HasValue ? bill.Invdate.Value.ToString("yyyy-MM-dd") : (doc?.InvoiceDate.HasValue == true ? doc.InvoiceDate.Value.ToString("yyyy-MM-dd") : string.Empty),
                InvoiceValue = bill.InvoiceValue ?? doc?.InvoiceValue,
                InvValCurrencyId = bill.InvoiceCurrencyId ?? (doc?.InvoiceCurrencyId ?? string.Empty),
                BlNo = bill.Blno ?? string.Empty,
                BlDate = bill.Bldate.HasValue ? bill.Bldate.Value.ToString("yyyy-MM-dd") : (doc?.Bldate.HasValue == true ? doc.Bldate.Value.ToString("yyyy-MM-dd") : string.Empty),
                BeNo = bill.Beno ?? (doc?.Beno ?? string.Empty),
                BeDate = bill.Bedate.HasValue ? bill.Bedate.Value.ToString("yyyy-MM-dd") : (doc?.Bedate.HasValue == true ? doc.Bedate.Value.ToString("yyyy-MM-dd") : string.Empty),
                ContainerNo = bill.ContainerNo ?? (doc?.ContainerNo ?? string.Empty),
                ContainerSize = doc?.ContainerSize ?? string.Empty,
                LcaNo = doc?.Lcano ?? string.Empty,
                DischargeDate = doc?.Dischargedate.HasValue == true ? doc.Dischargedate.Value.ToString("yyyy-MM-dd") : string.Empty,
                MaterialDescription = bill.MaterialDescription ?? (doc?.MaterialDescription ?? string.Empty),
                Quantity = bill.Quantity ?? doc?.Quntity1,
                QuantityUnitId = bill.QunitTypeId ?? doc?.Unit1,
                Weight = bill.DocWeight ?? doc?.Quntity2,
                WeightUnitId = bill.WunitTypeId ?? doc?.Unit2,
                ForwarderId = doc?.NameOfFreightForwarder,
                VesselRottNo = bill.Rotno ?? (doc?.VesselRottNo ?? string.Empty),
                Remarks = bill.Remarks ?? (doc?.Remarks ?? string.Empty),
                ConsoleNo = doc?.ConsoleNo ?? string.Empty,
                DestinationId = bill.Destination ?? string.Empty,
                AgComm = billAgComm,
                OnInvVal = billOnInvVal,
                Amount = billAgencyAmount,
                SpecialDiscount = bill.SpecialDiscount,
                CreatedAt = bill.Ldate ?? doc?.Ldate,
                UpdatedAt = bill.ModifyDate ?? doc?.ModifyDate,

                InvBdtRate = bill.AssessableRate ?? doc?.AssessableRate,
                InvBdtTotal = billInvBdtTotal,
                NoTransport = bill.NumberOfTransport,
                DemarageDay = bill.NumberOfDemerageDay,
                UndertakingNo = bill.UndertakingNo ?? doc?.UndertakingNo,
                ArrivalDate = bill.ArrivalDate.HasValue ? bill.ArrivalDate.Value.ToString("yyyy-MM-dd") : (doc?.Ata.HasValue == true ? doc.Ata.Value.ToString("yyyy-MM-dd") : (doc?.Shiparriveddate.HasValue == true ? doc.Shiparriveddate.Value.ToString("yyyy-MM-dd") : string.Empty)),
                EfrNo = bill.Efrno ?? string.Empty,
                EfrDate = bill.Efrdate.HasValue ? bill.Efrdate.Value.ToString("yyyy-MM-dd") : string.Empty,
                RotNo = bill.Rotno ?? doc?.VesselRottNo ?? string.Empty,
                Hawb = doc?.Hawb ?? string.Empty,
                PackQty = doc?.PackingQuantity,
                PackQtyUnitId = doc?.PackingUnitType ?? string.Empty,
                EtaDeliveryDate = doc?.Eta.HasValue == true ? doc.Eta.Value.ToString("yyyy-MM-dd") : string.Empty,
                ActualDeliveryDate = bill.DeliveryDate.HasValue ? bill.DeliveryDate.Value.ToString("yyyy-MM-dd") : (doc?.DateOfClearence.HasValue == true ? doc.DateOfClearence.Value.ToString("yyyy-MM-dd") : (doc?.Ata.HasValue == true ? doc.Ata.Value.ToString("yyyy-MM-dd") : string.Empty)),
                UnstuffingDate = doc?.UnStuffingLocationDate.HasValue == true ? doc.UnStuffingLocationDate.Value.ToString("yyyy-MM-dd") : string.Empty,
                PlaceOfLoadingId = doc?.PlaceOfLoadingId ?? string.Empty,
                EtdDate = doc?.Etddate.HasValue == true ? doc.Etddate.Value.ToString("yyyy-MM-dd") : string.Empty,
                ShedYardId = doc?.ShedYardId ?? string.Empty,
                FreightChargeId = doc?.FreightCharge ?? string.Empty
            };
        }

        #region Preview, save and delete with journal voucher (usp_JobBill_SaveAndPost)
        public Task<OfrPostResultVM> PreviewJournalAsync(SaveBillRequestDto request, UserInfoViewModel? userInfo) =>
            PostAsync("PREVIEW", request, userInfo);

        public async Task<CommonReturnViewModel> SaveBillAsync(SaveBillRequestDto request, UserInfoViewModel? userInfo)
        {
            var result = await PostAsync("SAVE", request, userInfo);
            return new CommonReturnViewModel { Success = result.Success, Message = result.Message, Data = new { billNo = result.ReferenceNo, voucherNo = result.VoucherNo } };
        }

        public async Task<CommonReturnViewModel> DeleteBillsAsync(List<string> billNos, UserInfoViewModel? userInfo)
        {
            var result = await AccountPosting.PostAsync(_db, PostProcedure, "DELETE", "BillNosJson", billNos ?? new List<string>(), ToUser(userInfo));
            return new CommonReturnViewModel { Success = result.Success, Message = result.Message };
        }

        private Task<OfrPostResultVM> PostAsync(string action, SaveBillRequestDto request, UserInfoViewModel? userInfo)
        {
            if (request.AgComm < 0 || request.OnInvVal < 0)
            {
                return Task.FromResult(new OfrPostResultVM
                {
                    Success = false,
                    Message = "Agency commission values cannot be negative."
                });
            }

            var minAgComm = request.AgComm ?? 0m;
            var onInvPct = request.OnInvVal ?? 0m;
            var assessableValue = request.AssessableValue ?? 0m;
            var onInvAmount = Math.Round((assessableValue * onInvPct) / 100m, 0, MidpointRounding.AwayFromZero);
            var finalAgComm = Math.Max(minAgComm, onInvAmount);

            var chcTotal = (request.ChcItems ?? new()).Sum(x => x.BillAmount ?? 0m);
            var expTotal = (request.ExpenseItems ?? new()).Sum(x => x.BillAmt ?? 0m);
            var billAmount = chcTotal + expTotal + finalAgComm;

            var bill = new
            {
                billNo = request.BillNo,
                billDate = AccountPosting.ParseDate(request.BillDate)?.ToString("yyyy-MM-dd"),
                jobNo = request.JobNo,
                customerId = request.CustomerId,
                shipmentModeId = request.ShipmentModeId,
                destinationId = request.DestinationId,
                remarks = request.Remarks,
                agComm = finalAgComm,
                onInvVal = onInvPct,
                amount = billAmount,
                specialDiscount = request.SpecialDiscount,
                lcValue = request.LcValue,
                lcValCurrencyId = request.LcValCurrencyId,
                invoiceValue = request.InvoiceValue,
                invValCurrencyId = request.InvValCurrencyId,
                assessableRate = request.AssessableRate,
                assessableValue = request.AssessableValue,
                chcItems = (request.ChcItems ?? new()).Select(x => new { chcid = x.Chcid, billHead = x.BillHead, description = x.Description, billAmount = x.BillAmount, isReceiptable = x.IsReceiptable }),
                expenseItems = (request.ExpenseItems ?? new()).Select(x => new { expenseHeadId = x.ExpenseHeadId, billHead = x.BillHead, confirmAmt = x.ConfirmAmt, billAmt = x.BillAmt })
            };
            return AccountPosting.PostAsync(_db, PostProcedure, action, "BillJson", bill, ToUser(userInfo));
        }

        private static PostingUser ToUser(UserInfoViewModel? user) =>
            new(user?.Username, user?.EmployeeId, user?.CompanyCode, user?.IPAddress, user?.MacAddress);
        #endregion

        #region JV view and Voucher Report (Rpt_proc_VoucherReport)
        public Task<OfrVoucherReportVM> GetVouchersAsync(IEnumerable<string> billNos, bool ledger = false) =>
            AccountPosting.ReportAsync(_db, AccountPosting.Bill, billNos, ledger);
        #endregion

        public async Task<byte[]> GenerateBillPdfAsync(string billNo)
        {
            if (string.IsNullOrWhiteSpace(billNo))
                return Array.Empty<byte>();

            var bill = await _billEntryRepository.All().AsNoTracking()
                .FirstOrDefaultAsync(b => b.BillNo == billNo);

            if (bill == null)
                return Array.Empty<byte>();

            GCTL.Data.Models.SepDocumentation? doc = null;
            if (!string.IsNullOrEmpty(bill.JobNo))
            {
                doc = await _sepDocumentationRepository.All().AsNoTracking()
                    .FirstOrDefaultAsync(d => d.JobNo == bill.JobNo);
            }

            string customerCode = bill.CustomerId ?? doc?.CustomerId ?? string.Empty;
            SalesCustomer? customer = null;
            if (!string.IsNullOrEmpty(customerCode))
            {
                customer = await _customerRepository.All().AsNoTracking()
                    .FirstOrDefaultAsync(c => c.CustomerCode == customerCode || c.CustomerId == customerCode);
            }

            // Units lookup
            Dictionary<string, string> unitDict = new();
            if (_unitRepository != null)
            {
                var units = await _unitRepository.All().AsNoTracking().ToListAsync();
                unitDict = units.ToDictionary(u => u.UnitTypId, u => u.UnitTypeName ?? u.ShortName ?? u.UnitTypId);
            }

            // Currency lookup
            Dictionary<string, string> currDict = new();
            if (_currencyRepository != null)
            {
                var currs = await _currencyRepository.All().AsNoTracking().ToListAsync();
                currDict = currs.ToDictionary(c => c.CurrencyId, c => c.ShortName ?? c.CurrencyName ?? c.CurrencyId);
            }

            // Port lookup
            Dictionary<string, string> portDict = new();
            if (_portNameRepository != null)
            {
                var ports = await _portNameRepository.All().AsNoTracking().ToListAsync();
                portDict = ports.ToDictionary(p => p.PortNameId, p => p.PortName ?? p.ShortName ?? p.PortNameId);
            }

            // Customer Name & Address
            string custName = customer?.CustomerName ?? bill.CustomerId ?? doc?.CustomerId ?? string.Empty;
            string custAddress = bill.Address ?? customer?.CustomerAddress ?? doc?.CustomerAddress ?? string.Empty;

            // Formatted units
            string qUnitId = bill.QunitTypeId ?? doc?.Unit1 ?? string.Empty;
            string qUnitName = unitDict.TryGetValue(qUnitId, out var qun) ? qun : qUnitId;
            decimal? qty = bill.Quantity ?? doc?.Quntity1;
            string qtyStr = qty.HasValue ? $"{qty.Value:0.00} {qUnitName}".Trim() : string.Empty;

            string packUnitId = doc?.PackingUnitType ?? string.Empty;
            string packUnitName = unitDict.TryGetValue(packUnitId, out var pun) ? pun : packUnitId;
            decimal? packQty = doc?.PackingQuantity;
            string packQtyStr = packQty.HasValue ? $"{packQty.Value:0.00} {packUnitName}".Trim() : "0.00";

            string wUnitId = bill.WunitTypeId ?? doc?.Unit2 ?? string.Empty;
            string wUnitName = unitDict.TryGetValue(wUnitId, out var wun) ? wun : wUnitId;
            decimal? weight = bill.DocWeight ?? doc?.Quntity2;
            string weightStr = weight.HasValue ? $"{weight.Value:0.00} {wUnitName}".Trim() : string.Empty;

            // Currency name
            string currId = bill.InvoiceCurrencyId ?? doc?.InvoiceCurrencyId ?? "USD";
            string currName = currDict.TryGetValue(currId, out var cn) ? cn : currId;

            // Destination
            string destId = bill.Destination ?? string.Empty;
            string destName = portDict.TryGetValue(destId, out var dn) ? dn : destId;

            // Query CHC items
            var chcItems = await _billChcRepository.All().AsNoTracking()
                .Where(c => c.BillNo == billNo)
                .ToListAsync();

            // Query Detail items
            var detailItems = await _billDetailRepository.All().AsNoTracking()
                .Where(d => d.BillNo == billNo)
                .ToListAsync();

            var heads = await _expHeadRepository.All().AsNoTracking().ToListAsync();
            var headDict = heads.ToDictionary(h => h.ExpenseHeadId, h => h);

            // Categorize items
            var receiptableList = new List<JobBillPrintChargeItem>();
            var nonReceiptableList = new List<JobBillPrintChargeItem>();
            var transportList = new List<JobBillPrintChargeItem>();
            var agencyList = new List<JobBillPrintChargeItem>();

            decimal? commPercent = bill.OnInvoiceValue ?? doc?.CommOnInvoiceValue;
            string percentSuffix = (commPercent.HasValue && commPercent.Value > 0)
                ? $" ({commPercent.Value:0.##}%)"
                : string.Empty;

            // Process CHC items
            foreach (var chc in chcItems)
            {
                var head = chc.BillHead ?? chc.ChcheadDescription ?? string.Empty;
                decimal amt = chc.BillAmount ?? 0m;
                if (amt == 0 && string.IsNullOrWhiteSpace(head)) continue;

                if (head.Contains("Transport", StringComparison.OrdinalIgnoreCase))
                {
                    transportList.Add(new JobBillPrintChargeItem { Particulars = head, Amount = amt });
                }
                else if (head.Contains("Agency", StringComparison.OrdinalIgnoreCase))
                {
                    var agencyHead = (!string.IsNullOrEmpty(percentSuffix) && !head.Contains("(") && !head.Contains("%"))
                        ? $"{head}{percentSuffix}"
                        : head;
                    agencyList.Add(new JobBillPrintChargeItem { Particulars = agencyHead, Amount = amt });
                }
                else if (string.Equals(chc.IsReceiptable, "Y", StringComparison.OrdinalIgnoreCase))
                {
                    receiptableList.Add(new JobBillPrintChargeItem { Particulars = head, Amount = amt });
                }
                else
                {
                    nonReceiptableList.Add(new JobBillPrintChargeItem { Particulars = head, Amount = amt });
                }
            }

            // Process Detail items
            foreach (var det in detailItems)
            {
                var head = det.BillHead ?? string.Empty;
                decimal amt = det.ExpenseBillAmount ?? det.ActualAmount ?? 0m;
                if (amt == 0 && string.IsNullOrWhiteSpace(head)) continue;

                headDict.TryGetValue(det.ExpenseHeadId ?? string.Empty, out var eh);
                string isRec = eh?.IsReceiptable ?? string.Empty;

                if (head.Contains("Transport", StringComparison.OrdinalIgnoreCase))
                {
                    transportList.Add(new JobBillPrintChargeItem { Particulars = head, Amount = amt });
                }
                else if (head.Contains("Agency", StringComparison.OrdinalIgnoreCase))
                {
                    var agencyHead = (!string.IsNullOrEmpty(percentSuffix) && !head.Contains("(") && !head.Contains("%"))
                        ? $"{head}{percentSuffix}"
                        : head;
                    agencyList.Add(new JobBillPrintChargeItem { Particulars = agencyHead, Amount = amt });
                }
                else if (string.Equals(isRec, "Y", StringComparison.OrdinalIgnoreCase))
                {
                    receiptableList.Add(new JobBillPrintChargeItem { Particulars = head, Amount = amt });
                }
                else
                {
                    nonReceiptableList.Add(new JobBillPrintChargeItem { Particulars = head, Amount = amt });
                }
            }

            // If Agency Commission was set on the bill and not already listed
            decimal agComm = bill.MinimumAgencyCommission ?? 0m;
            if (agComm > 0 && !agencyList.Any())
            {
                agencyList.Add(new JobBillPrintChargeItem { Particulars = $"Agency Commission{percentSuffix}", Amount = agComm });
            }

            decimal recSub = receiptableList.Sum(x => x.Amount);
            decimal nonRecSub = nonReceiptableList.Sum(x => x.Amount);
            decimal transSub = transportList.Sum(x => x.Amount);
            decimal agencySub = agencyList.Sum(x => x.Amount);

            decimal grandTotal = bill.BillAmount ?? (recSub + nonRecSub + transSub + agencySub);
            decimal deductions = bill.SpecialDiscount ?? 0m;
            decimal netDue = grandTotal - deductions;

            var printModel = new JobBillPrintVM
            {
                BillNo = bill.BillNo ?? string.Empty,
                BillDate = bill.BillDate.HasValue ? bill.BillDate.Value.ToString("dd/MM/yyyy") : string.Empty,
                JobNo = bill.JobNo ?? (doc?.JobNo ?? string.Empty),
                CustomerName = custName,
                CustomerAddress = custAddress,
                MaterialDescription = bill.MaterialDescription ?? (doc?.MaterialDescription ?? string.Empty),
                Quantity = qtyStr,
                PackingQuantity = packQtyStr,
                BlNo = bill.Blno ?? (doc?.BillNo ?? string.Empty),
                BlDate = bill.Bldate.HasValue ? bill.Bldate.Value.ToString("dd/MM/yyyy") : (doc?.Bldate.HasValue == true ? doc.Bldate.Value.ToString("dd/MM/yyyy") : string.Empty),
                BeNo = bill.Beno ?? (doc?.Beno ?? string.Empty),
                BeDate = bill.Bedate.HasValue ? bill.Bedate.Value.ToString("dd/MM/yyyy") : (doc?.Bedate.HasValue == true ? doc.Bedate.Value.ToString("dd/MM/yyyy") : string.Empty),
                Weight = weightStr,
                InvoiceNo = bill.Invno ?? (doc?.InvoiceNo ?? string.Empty),
                InvoiceDate = bill.Invdate.HasValue ? bill.Invdate.Value.ToString("dd/MM/yyyy") : (doc?.InvoiceDate.HasValue == true ? doc.InvoiceDate.Value.ToString("dd/MM/yyyy") : string.Empty),
                ExpNo = doc?.ExpNo ?? string.Empty,
                ExpDate = doc?.ExpDate.HasValue == true ? doc.ExpDate.Value.ToString("dd/MM/yyyy") : string.Empty,
                HawbNo = doc?.Hawb ?? string.Empty,
                Destination = destName,
                DocRecvDate = bill.DocRecvDate.HasValue ? bill.DocRecvDate.Value.ToString("dd/MM/yyyy") : (doc?.DocReceivedDate.HasValue == true ? doc.DocReceivedDate.Value.ToString("dd/MM/yyyy") : string.Empty),
                ArrivalDate = bill.ArrivalDate.HasValue ? bill.ArrivalDate.Value.ToString("dd/MM/yyyy") : (doc?.Ata.HasValue == true ? doc.Ata.Value.ToString("dd/MM/yyyy") : string.Empty),
                DeliveryDate = bill.DeliveryDate.HasValue ? bill.DeliveryDate.Value.ToString("dd/MM/yyyy") : (doc?.DateOfClearence.HasValue == true ? doc.DateOfClearence.Value.ToString("dd/MM/yyyy") : string.Empty),
                LcNo = doc?.Lcno ?? (doc?.Lcano ?? string.Empty),
                LcDate = doc?.Lcdate.HasValue == true ? doc.Lcdate.Value.ToString("dd/MM/yyyy") : string.Empty,
                Currency = currName,
                InvoiceValue = bill.InvoiceValue ?? doc?.InvoiceValue,
                AssessableValue = bill.AssessableValue ?? doc?.AssessableValue,
                ReceiptableItems = receiptableList,
                ReceiptableSubtotal = recSub,
                NonReceiptableItems = nonReceiptableList,
                NonReceiptableSubtotal = nonRecSub,
                TransportItems = transportList,
                TransportSubtotal = transSub,
                AgencyCommissionItems = agencyList,
                AgencyCommissionSubtotal = agencySub,
                TotalAmount = grandTotal,
                Deductions = deductions > 0 ? deductions : null,
                NetDue = netDue,
                Remarks = bill.Remarks ?? string.Empty,
                InWords = JobBillPdfGenerator.ConvertToWords(netDue)
            };

            return JobBillPdfGenerator.GeneratePdf(printModel);
        }
    }
}
