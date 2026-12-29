(function () {
    'use strict';

    let currentPage = 1;
    let pageSize = 25;
    let totalRows = 0;
    let totalPages = 1;
    let lastSummary = null;
    let fpFrom = null;
    let fpTo = null;
    let isApplyingQuickRange = false;
    let searchTimer = null;

    function toUrl(u) {
        return (window.resolveUrl && typeof window.resolveUrl === 'function') ? window.resolveUrl(u) : u;
    }

    function esc(str) {
        if (str === null || str === undefined) return '';
        return String(str)
            .replace(/&/g, '&amp;')
            .replace(/</g, '&lt;')
            .replace(/>/g, '&gt;')
            .replace(/"/g, '&quot;')
            .replace(/'/g, '&#39;');
    }

    function fmtNum(val) {
        const num = parseFloat(val) || 0;
        return num.toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
    }

    function fmtDateDisplay(dtStr) {
        if (!dtStr) return '';
        const d = new Date(dtStr);
        if (isNaN(d.getTime())) return '';
        const dd = String(d.getDate()).padStart(2, '0');
        const mm = String(d.getMonth() + 1).padStart(2, '0');
        const yyyy = d.getFullYear();
        return `${dd}/${mm}/${yyyy}`;
    }

    function fmtTimeDisplay(dtStr) {
        if (!dtStr) return '';
        const d = new Date(dtStr);
        if (isNaN(d.getTime())) return '';
        let hours = d.getHours();
        const mins = String(d.getMinutes()).padStart(2, '0');
        const ampm = hours >= 12 ? 'PM' : 'AM';
        hours = hours % 12;
        if (hours === 0) hours = 12;
        return `${String(hours).padStart(2, '0')}:${mins} ${ampm}`;
    }

    function toIsoDate(d) {
        const dd = String(d.getDate()).padStart(2, '0');
        const mm = String(d.getMonth() + 1).padStart(2, '0');
        const yyyy = d.getFullYear();
        return `${yyyy}-${mm}-${dd}`;
    }

    function parseDateInput(val) {
        if (!val) return null;
        const s = val.trim();
        if (/^\d{4}-\d{2}-\d{2}$/.test(s)) return s;
        const parts = s.split('/');
        if (parts.length === 3) {
            const d = parseInt(parts[0], 10);
            const m = parseInt(parts[1], 10) - 1;
            const y = parseInt(parts[2], 10);
            const dt = new Date(y, m, d);
            if (!isNaN(dt.getTime())) return toIsoDate(dt);
        }
        return null;
    }

    function getFp(id) {
        const el = document.getElementById(id);
        if (!el) return null;
        return $(el).data('customFpInstance') || el._flatpickr || null;
    }

    function getFromDateIso() {
        const fp = getFp('fFrom');
        if (fp && fp.selectedDates && fp.selectedDates.length > 0) {
            return toIsoDate(fp.selectedDates[0]);
        }
        return parseDateInput($('#fFrom').val());
    }

    function getToDateIso() {
        const fp = getFp('fTo');
        if (fp && fp.selectedDates && fp.selectedDates.length > 0) {
            return toIsoDate(fp.selectedDates[0]);
        }
        return parseDateInput($('#fTo').val());
    }

    function getFilterVal(id) {
        const v = $('#' + id).val();
        return v ? v : 'All';
    }

    function calculateQuickRange(code) {
        const today = new Date();
        let from = new Date(today);
        switch (code) {
            case 'today':
                break;
            case '1w':
                from.setDate(today.getDate() - 7);
                break;
            case '1m':
                from.setMonth(today.getMonth() - 1);
                break;
            case '3m':
                from.setMonth(today.getMonth() - 3);
                break;
            case '6m':
                from.setMonth(today.getMonth() - 6);
                break;
            case '1y':
                from.setFullYear(today.getFullYear() - 1);
                break;
            default:
                return null;
        }
        return { from: from, to: today };
    }

    function setQuickRangeDropdownValue(val) {
        $('#filterQuickRange').val(val);
        if (typeof window.reinitCustomDropdownById === 'function') {
            window.reinitCustomDropdownById('filterQuickRange');
        }
    }

    function setDateValue(id, dateObj) {
        const el = document.getElementById(id);
        if (!el || !dateObj) return;
        const fp = getFp(id);
        const dmy = fmtDateDisplay(dateObj);
        const iso = toIsoDate(dateObj);
        if (fp && typeof fp.setDate === 'function') {
            fp.setDate(dateObj, false);
            if (fp.altInput) fp.altInput.value = dmy;
            el.value = iso;
        } else if (window.custom_Datepicker && typeof window.custom_Datepicker.setValue === 'function') {
            window.custom_Datepicker.setValue('#' + id, dateObj);
        } else {
            el.value = iso;
        }
    }

    function applyQuickRange(code, shouldLoad) {
        const dates = calculateQuickRange(code);
        if (!dates) return;

        isApplyingQuickRange = true;
        setDateValue('fFrom', dates.from);
        setDateValue('fTo', dates.to);
        const toFp = getFp('fTo');
        if (toFp) toFp.set('minDate', dates.from);
        setTimeout(function () { isApplyingQuickRange = false; }, 50);

        if (shouldLoad !== false) {
            currentPage = 1;
            loadReport();
        }
    }

    function initDatePickers() {
        const defaultDates = calculateQuickRange('3m');
        if (window.custom_Datepicker && typeof window.custom_Datepicker.initAll === 'function') {
            window.custom_Datepicker.initAll('#earFilterForm input.custom-datepicker:not(.flatpickr-alt-input):not([type="hidden"])');
        }
        isApplyingQuickRange = true;
        setDateValue('fFrom', defaultDates.from);
        setDateValue('fTo', defaultDates.to);
        const toFp = getFp('fTo');
        if (toFp) toFp.set('minDate', defaultDates.from);
        setTimeout(function () { isApplyingQuickRange = false; }, 50);

        $('#fFrom').on('change', function () {
            if (isApplyingQuickRange) return;
            setQuickRangeDropdownValue('custom');
            const fromFp = getFp('fFrom');
            const fToFp = getFp('fTo');
            if (fToFp) {
                fToFp.set('minDate', (fromFp && fromFp.selectedDates && fromFp.selectedDates.length > 0) ? fromFp.selectedDates[0] : null);
            }
            currentPage = 1;
            loadReport();
        });

        $('#fTo').on('change', function () {
            if (isApplyingQuickRange) return;
            setQuickRangeDropdownValue('custom');
            currentPage = 1;
            loadReport();
        });
    }

    function buildQueryParams(includePaging) {
        const params = {
            CompanyCode: getFilterVal('fCo'),
            BranchCode: getFilterVal('fBr'),
            EmployeeAccCode: getFilterVal('fEmp'),
            FromDate: getFromDateIso() || '',
            ToDate: getToDateIso() || '',
            TxType: getFilterVal('fTxType'),
            SearchText: ($('#earSearch').val() || '').trim()
        };
        if (includePaging) {
            params.PageNumber = currentPage;
            params.PageSize = pageSize;
        }
        return params;
    }

    function loadReport() {
        const params = buildQueryParams(true);
        $('#earTableBody').html(
            '<tr><td colspan="11" class="text-center py-4 text-muted"><i class="fas fa-spinner fa-spin me-2"></i>Loading Employee Advance data...</td></tr>'
        );

        $.ajax({
            url: toUrl('/EmployeeAdvanceReport/GetReport'),
            type: 'GET',
            data: params,
            success: function (res) {
                if (res && res.success && res.data) {
                    renderDashboard(res.data.summary);
                    renderTable(res.data);
                } else {
                    renderEmpty(res ? res.message : 'No records found.');
                }
            },
            error: function () {
                renderEmpty('Failed to load Employee Advance Report.');
            }
        });
    }

    function renderDashboard(s) {
        if (!s) return;
        lastSummary = s;
        $('#cardOpening').text(fmtNum(s.openingBalance));
        $('#cardAdvance').text(fmtNum(s.advanceTaken));
        $('#cardAdvanceSub').text(`${s.advanceCount || 0} advance voucher(s)`);
        $('#cardExpense').text(fmtNum(s.totalExpense));
        $('#cardExpenseSub').text(`${s.expenseCount || 0} expense item(s)`);
        $('#cardClosing').text(fmtNum(s.closingBalance));
        $('#earPeriodBadge').text(`${s.employeeName || 'All Employees'} | ${fmtDateDisplay(s.fromDate)} - ${fmtDateDisplay(s.toDate)}`);
    }

    function renderTable(data) {
        const rows = data.rows || [];
        totalRows = data.totalRows || 0;
        currentPage = data.pageNumber || 1;
        const effectiveSize = pageSize > 0 ? pageSize : Math.max(totalRows, 1);
        totalPages = Math.max(1, Math.ceil(totalRows / effectiveSize));

        if (rows.length === 0) {
            renderEmpty('No transactions found for the selected filters.');
            return;
        }

        let html = '';
        if (currentPage === 1 && lastSummary) {
            html += `<tr class="table-light fw-semibold">
                <td class="text-center">—</td>
                <td><div>${fmtDateDisplay(lastSummary.fromDate)}</div><div class="small text-muted" style="font-size:10px;">Opening</div></td>
                <td><span class="badge bg-secondary">Opening</span></td>
                <td>${esc(lastSummary.employeeName)}</td>
                <td>—</td>
                <td>—</td>
                <td>—</td>
                <td>Opening Balance (Before ${fmtDateDisplay(lastSummary.fromDate)})</td>
                <td class="text-end">-</td>
                <td class="text-end">-</td>
                <td class="text-end fw-bold text-primary">${fmtNum(lastSummary.openingBalance)}</td>
            </tr>`;
        }
        rows.forEach(function (r) {
            const isAdv = (r.txType || '').toLowerCase() === 'advance';
            const rowCls = isAdv ? 'ear-row-advance' : '';
            const badge = isAdv
                ? '<span class="badge-adv">Advance</span>'
                : '<span class="badge-exp">Expense</span>';

            let voucherCellHtml = esc(r.voucherOrOfrNo);
            if (r.voucherOrOfrNo && r.voucherOrOfrNo !== r.voucherNo) {
                const ofrLink = `<a href="javascript:void(0)" class="ear-ofr-link fw-semibold" data-ofr="${esc(r.voucherOrOfrNo)}" title="Click to view full OFR Details">${esc(r.voucherOrOfrNo)}</a>`;
                const jvLink = r.voucherNo
                    ? `<div class="small mt-1"><a href="javascript:void(0)" class="ear-jv-link text-primary fw-semibold" data-voucher="${esc(r.voucherNo)}" title="Click to view Journal Voucher">${esc(r.voucherNo)}</a></div>`
                    : '';
                voucherCellHtml = `<div>${ofrLink}</div>${jvLink}`;
            } else if (r.voucherNo) {
                voucherCellHtml = `<a href="javascript:void(0)" class="ear-jv-link text-primary fw-semibold" data-voucher="${esc(r.voucherNo)}" title="Click to view Journal Voucher">${esc(r.voucherNo)}</a>`;
            }

            html += `<tr class="${rowCls}">
                <td class="text-center">${r.rowNum}</td>
                <td><div>${fmtDateDisplay(r.txDate)}</div><div class="small text-muted" style="font-size:10px;">${fmtTimeDisplay(r.txDate)}</div></td>
                <td>${badge}</td>
                <td>${esc(r.employeeName)}</td>
                <td>${voucherCellHtml}</td>
                <td>${esc(r.jobNo)}</td>
                <td>${esc(r.customerName)}</td>
                <td>${esc(r.expenseHead)}${r.remarks ? `<div class="small text-muted">${esc(r.remarks)}</div>` : ''}</td>
                <td class="text-end text-success fw-semibold">${r.advanceAmount > 0 ? fmtNum(r.advanceAmount) : '-'}</td>
                <td class="text-end text-danger fw-semibold">${r.expenseAmount > 0 ? fmtNum(r.expenseAmount) : '-'}</td>
                <td class="text-end fw-bold">${fmtNum(r.runningBalance)}</td>
            </tr>`;
        });

        $('#earTableBody').html(html);
        renderPagination();
    }

    function renderEmpty(msg) {
        $('#earTableBody').html(`<tr><td colspan="11" class="text-center py-4 text-muted">${esc(msg)}</td></tr>`);
        totalRows = 0;
        totalPages = 1;
        $('#earPagingInfo').text('Showing 0 to 0 of 0 entries');
        $('#earPagination').empty();
    }

    function renderPagination() {
        if (totalRows === 0) {
            $('#earPagingInfo').text('Showing 0 to 0 of 0 entries');
            $('#earPagination').empty();
            return;
        }

        const effectiveSize = pageSize > 0 ? pageSize : totalRows;
        const start = (currentPage - 1) * effectiveSize + 1;
        const end = Math.min(currentPage * effectiveSize, totalRows);
        $('#earPagingInfo').text(`Showing ${start} to ${end} of ${totalRows} entries`);

        let html = '';
        html += `<li class="page-item ${currentPage <= 1 ? 'disabled' : ''}">
                    <a class="page-link ear-page-btn" href="javascript:void(0)" data-page="${currentPage - 1}">Prev</a>
                 </li>`;

        const maxVisible = 5;
        let pStart = Math.max(1, currentPage - 2);
        let pEnd = Math.min(totalPages, pStart + maxVisible - 1);
        if (pEnd - pStart < maxVisible - 1) {
            pStart = Math.max(1, pEnd - maxVisible + 1);
        }

        for (let p = pStart; p <= pEnd; p++) {
            html += `<li class="page-item ${p === currentPage ? 'active' : ''}">
                        <a class="page-link ear-page-btn" href="javascript:void(0)" data-page="${p}">${p}</a>
                     </li>`;
        }

        html += `<li class="page-item ${currentPage >= totalPages ? 'disabled' : ''}">
                    <a class="page-link ear-page-btn" href="javascript:void(0)" data-page="${currentPage + 1}">Next</a>
                 </li>`;

        $('#earPagination').html(html);
    }

    function triggerExport(format) {
        if (!format) return;
        const q = $.param(buildQueryParams(false));
        if (format === 'preview') {
            window.open(toUrl(`/EmployeeAdvanceReport/ExportPdf?${q}&preview=true`), '_blank');
        } else if (format === 'pdf') {
            window.location.href = toUrl(`/EmployeeAdvanceReport/ExportPdf?${q}`);
        } else if (format === 'excel') {
            window.location.href = toUrl(`/EmployeeAdvanceReport/ExportExcel?${q}`);
        }
        $('#fExport').val('');
    }

    function onCompanyChange() {
        const companyCode = getFilterVal('fCo');
        $.getJSON(toUrl('/EmployeeAdvanceReport/GetBranches'), { companyCode: companyCode }, function (branches) {
            const $b = $('#fBr');
            $b.empty().append('<option value="All">All Branches</option>');
            if (branches && branches.length > 0) {
                branches.forEach(function (br) {
                    $b.append(`<option value="${esc(br.code)}">${esc(br.name)}</option>`);
                });
            }
            if (typeof window.reinitCustomDropdownById === 'function') {
                window.reinitCustomDropdownById('fBr');
            }
            currentPage = 1;
            loadReport();
        });
    }

    function resetFilters() {
        const defaultCo = $('#fCo option[value="001"]').length ? '001' : ($('#fCo option:eq(1)').val() || 'All');
        $('#fCo').val(defaultCo);
        $('#fBr').val('All');
        $('#fEmp').val('All');
        $('#fTxType').val('All');
        $('#earSearch').val('');
        $('#fExport').val('');

        if (typeof window.reinitCustomDropdownById === 'function') {
            ['fCo', 'fBr', 'fEmp', 'fTxType'].forEach(window.reinitCustomDropdownById);
        }

        setQuickRangeDropdownValue('3m');
        applyQuickRange('3m', true);
    }

    $(document).ready(function () {
        if (typeof window.initCustomDropdowns === 'function') {
            window.initCustomDropdowns('#earFilterForm', false);
        }

        initDatePickers();
        setQuickRangeDropdownValue('3m');

        $('#fCo').on('change', onCompanyChange);
        $('#fBr, #fEmp, #fTxType').on('change', function () {
            currentPage = 1;
            loadReport();
        });
        $('#filterQuickRange').on('change', function () {
            applyQuickRange($(this).val(), true);
        });

        $(document).on('click', '.custom-dd-option, .custom-dd-item, .custom-dd-clear, .custom-dd-clear-icon', function () {
            const origId = $(this).closest('.custom-dd-wrapper').prev('select').attr('id');
            setTimeout(function () {
                if (origId === 'filterQuickRange') {
                    const code = $('#filterQuickRange').val();
                    if (code) applyQuickRange(code, true);
                } else if (origId === 'fCo') {
                    onCompanyChange();
                } else if (origId === 'fBr' || origId === 'fEmp' || origId === 'fTxType') {
                    const $sel = $('#' + origId);
                    if (!$sel.val()) {
                        $sel.val('All');
                        if (typeof window.reinitCustomDropdownById === 'function') {
                            window.reinitCustomDropdownById(origId);
                        }
                    }
                    currentPage = 1;
                    loadReport();
                }
            }, 40);
        });

        $('#fExport').on('change', function () {
            triggerExport($(this).val());
        });

        $('#btnResetFilters').on('click', resetFilters);

        $('#earPageSize').on('change', function () {
            const parsed = parseInt($(this).val(), 10);
            pageSize = isNaN(parsed) ? 25 : parsed;
            currentPage = 1;
            loadReport();
        });

        $('#earSearch').on('input', function () {
            clearTimeout(searchTimer);
            searchTimer = setTimeout(function () {
                currentPage = 1;
                loadReport();
            }, 350);
        });

        $(document).on('click', '.ear-page-btn', function () {
            const p = parseInt($(this).data('page'), 10);
            if (!isNaN(p) && p >= 1 && p <= totalPages && p !== currentPage) {
                currentPage = p;
                loadReport();
            }
        });

        $(document).on('click', '.ear-jv-link', function () {
            const vNo = $(this).data('voucher');
            if (!vNo) return;
            openVoucherModal(vNo);
        });

        $(document).on('click', '.ear-ofr-link', function () {
            const ofrNo = $(this).data('ofr');
            if (!ofrNo) return;
            openOfrModal(ofrNo);
        });

        loadReport();
    });

    function openOfrModal(ofrNo) {
        $('#ofrModalNoBadge').text(ofrNo);
        $('#earOfrModalBody').html(
            '<div class="text-center py-4 text-muted"><i class="fas fa-spinner fa-spin me-2"></i>Loading OFR details...</div>'
        );

        const modalEl = document.getElementById('earOfrModal');
        if (modalEl && typeof bootstrap !== 'undefined') {
            bootstrap.Modal.getOrCreateInstance(modalEl).show();
        } else {
            $('#earOfrModal').modal('show');
        }

        $.getJSON(toUrl('/EmployeeAdvanceReport/GetOfrDetails'), { ofrNo: ofrNo }, function (res) {
            if (!res || !res.success || !res.data) {
                $('#earOfrModalBody').html(`<div class="alert alert-warning mb-0">${esc(res ? res.message : 'OFR not found.')}</div>`);
                return;
            }
            const d = res.data;
            let totEst = 0, totAct = 0, totAdj = 0;
            let linesHtml = '';
            (d.lines || []).forEach(function (ln, idx) {
                totEst += parseFloat(ln.estimatedAmount) || 0;
                totAct += parseFloat(ln.actualAmount) || 0;
                totAdj += parseFloat(ln.adjustApprovalAmount) || 0;
                const isEmp = (ln.paymentMode || '').toLowerCase() === 'employee';
                linesHtml += `<tr class="${isEmp ? 'table-success' : ''}">
                    <td class="text-center">${idx + 1}</td>
                    <td>${esc(ln.expenseHead)}</td>
                    <td>${esc(ln.serviceType || '—')}</td>
                    <td><span class="badge ${isEmp ? 'bg-success' : 'bg-secondary'}">${esc(ln.paymentMode || 'Cash')}</span></td>
                    <td>${esc(ln.accountName || '—')}</td>
                    <td class="text-end">${fmtNum(ln.estimatedAmount)}</td>
                    <td class="text-end fw-semibold">${fmtNum(ln.actualAmount)}</td>
                    <td class="text-end fw-bold">${fmtNum(ln.adjustApprovalAmount)}</td>
                    <td>${esc(ln.remarks || '')}</td>
                </tr>`;
            });

            const bodyHtml = `
                <div class="row g-2 mb-3 small bg-light p-2 rounded border">
                    <div class="col-md-3"><strong>OFR No:</strong><br/>${esc(d.ofrNo)}</div>
                    <div class="col-md-2"><strong>OFR Date:</strong><br/>${fmtDateDisplay(d.ofrDate)}</div>
                    <div class="col-md-2"><strong>Approved Date:</strong><br/>${fmtDateDisplay(d.approvedDate)}</div>
                    <div class="col-md-3"><strong>Job No:</strong><br/>${esc(d.jobNo || '—')}</div>
                    <div class="col-md-2"><strong>Shipment Mode:</strong><br/>${esc(d.shipmentMode || '—')}</div>
                    <div class="col-md-6"><strong>Customer:</strong> ${esc(d.customerName || '—')}</div>
                    <div class="col-md-6"><strong>Approved By:</strong> ${esc(d.approvedUser || '—')}</div>
                </div>
                <div class="table-responsive">
                    <table class="table table-bordered table-sm mb-0" style="font-size:12px;">
                        <thead class="table-light">
                            <tr>
                                <th style="width:40px;">SL</th>
                                <th>Expense Head</th>
                                <th>Service Type</th>
                                <th style="width:85px;">Pay Mode</th>
                                <th>Employee / Account</th>
                                <th class="text-end" style="width:95px;">Estimated</th>
                                <th class="text-end" style="width:95px;">Actual</th>
                                <th class="text-end" style="width:105px;">Adjust Appr.</th>
                                <th>Remarks</th>
                            </tr>
                        </thead>
                        <tbody>${linesHtml}</tbody>
                        <tfoot class="table-light fw-bold">
                            <tr>
                                <td colspan="5" class="text-end">Total:</td>
                                <td class="text-end">${fmtNum(totEst)}</td>
                                <td class="text-end">${fmtNum(totAct)}</td>
                                <td class="text-end text-primary">${fmtNum(totAdj)}</td>
                                <td></td>
                            </tr>
                        </tfoot>
                    </table>
                </div>`;
            $('#earOfrModalBody').html(bodyHtml);
        }).fail(function () {
            $('#earOfrModalBody').html('<div class="alert alert-danger mb-0">Failed to load OFR details.</div>');
        });
    }

    function openVoucherModal(voucherNo) {
        $('#jvModalNoBadge').text(voucherNo);
        $('#earVoucherModalBody').html(
            '<div class="text-center py-4 text-muted"><i class="fas fa-spinner fa-spin me-2"></i>Loading voucher details...</div>'
        );

        const modalEl = document.getElementById('earVoucherModal');
        if (modalEl && typeof bootstrap !== 'undefined') {
            bootstrap.Modal.getOrCreateInstance(modalEl).show();
        } else {
            $('#earVoucherModal').modal('show');
        }

        $.getJSON(toUrl('/EmployeeAdvanceReport/GetVoucherDetails'), { voucherNo: voucherNo }, function (res) {
            if (!res || !res.success || !res.data) {
                $('#earVoucherModalBody').html(`<div class="alert alert-warning mb-0">${esc(res ? res.message : 'Voucher not found.')}</div>`);
                return;
            }
            const d = res.data;
            let totalDr = 0;
            let totalCr = 0;
            let linesHtml = '';
            (d.lines || []).forEach(function (ln, idx) {
                totalDr += parseFloat(ln.debitAmount) || 0;
                totalCr += parseFloat(ln.creditAmount) || 0;
                linesHtml += `<tr>
                    <td class="text-center">${idx + 1}</td>
                    <td>${esc(ln.accCode)}</td>
                    <td>${esc(ln.accountName)}</td>
                    <td>${esc(ln.description)}</td>
                    <td class="text-end text-success">${ln.debitAmount > 0 ? fmtNum(ln.debitAmount) : '-'}</td>
                    <td class="text-end text-danger">${ln.creditAmount > 0 ? fmtNum(ln.creditAmount) : '-'}</td>
                </tr>`;
            });

            const bodyHtml = `
                <div class="row g-2 mb-3 small bg-light p-2 rounded border">
                    <div class="col-md-2"><strong>Voucher No:</strong><br/>${esc(d.voucherNo)}</div>
                    <div class="col-md-2"><strong>Voucher Date:</strong><br/>${fmtDateDisplay(d.voucherDate)} ${fmtTimeDisplay(d.voucherDate)}</div>
                    <div class="col-md-2"><strong>Created By:</strong><br/><span class="fw-semibold text-primary">${esc(d.createdBy || 'System / Auto')}</span></div>
                    <div class="col-md-2"><strong>Approved By:</strong><br/><span class="fw-semibold text-success">${esc(d.approvedBy || '—')}</span></div>
                    <div class="col-md-2"><strong>Created Date:</strong><br/>${d.createdDate ? (fmtDateDisplay(d.createdDate) + ' ' + fmtTimeDisplay(d.createdDate)) : '—'}</div>
                    <div class="col-md-2"><strong>Source:</strong><br/><span class="text-dark fw-semibold">${esc(d.sourceInfo || 'System / Auto')}</span></div>
                    <div class="col-md-4 border-top pt-2 mt-2"><strong>Job / Invoice No:</strong> ${esc(d.invoiceNo || '—')}</div>
                    <div class="col-md-8 border-top pt-2 mt-2"><strong>Narration:</strong> ${esc(d.narration || '—')}</div>
                </div>
                <div class="table-responsive">
                    <table class="table table-bordered table-sm mb-0" style="font-size:12px;">
                        <thead class="table-light">
                            <tr>
                                <th style="width:40px;">SL</th>
                                <th style="width:130px;">Account Code</th>
                                <th>Account Head</th>
                                <th>Description</th>
                                <th class="text-end" style="width:110px;">Debit</th>
                                <th class="text-end" style="width:110px;">Credit</th>
                            </tr>
                        </thead>
                        <tbody>${linesHtml}</tbody>
                        <tfoot class="table-light fw-bold">
                            <tr>
                                <td colspan="4" class="text-end">Total:</td>
                                <td class="text-end text-success">${fmtNum(totalDr)}</td>
                                <td class="text-end text-danger">${fmtNum(totalCr)}</td>
                            </tr>
                        </tfoot>
                    </table>
                </div>`;
            $('#earVoucherModalBody').html(bodyHtml);
        }).fail(function () {
            $('#earVoucherModalBody').html('<div class="alert alert-danger mb-0">Failed to load voucher details.</div>');
        });
    }
})();
