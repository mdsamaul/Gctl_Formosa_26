(function ($) {
    'use strict';

    const AIR_HEADERS = [
        'SL No.', 'Job No', 'Job Date', 'Shipment Mode', 'Port', "Doc's Rec. Dt.",
        'Invoice No', 'Invoice Value', 'Material Name & Pkgs Qty', 'Express Name, Country',
        'L/C No.', 'Express/HAWB No', 'MAWB No', 'ETD Date', 'Flight Actual Arrival Dt.',
        'Arrival Notice Rcvd From Express Dt.', 'Bill of Entry No', 'Bill of Entry Date',
        'Actual Delivery Dt.', 'Shipment Status', 'Remarks'
    ];

    const SEA_HEADERS = [
        'SL No.', 'Job No', 'Job Date', 'Shipment Mode', 'Port', "Doc's Rec. Dt.",
        'Invoice No', 'Invoice Value', 'Container /Pkgs', 'Shipper', 'B/L No',
        'ETD Date', 'Final IGM Rec.Date', 'Ship Arrived', 'Unstaff/Discharge',
        'Docs. Bank Sign', 'B/E No.', 'B/E Date', 'Est. Delivery Dt.',
        'Actual Delivery Dt.', 'Shipment Status', 'Remarks', 'Term',
        'Vessel Name & R-No', 'Container No.', 'Forwarder Name & Phone No.'
    ];

    const state = {
        mode: 'Air',
        pageNumber: 1,
        pageSize: 10,
        totalCount: 0,
        totalPages: 0,
        isLoading: false,
        isProgrammaticDateUpdate: false,
        isSilentDropdownUpdate: false,
        searchTimer: null,
        currentRequest: null
    };

    function getDropdownValue(id) {
        const $el = $('#' + id);
        if (!$el.length) return '';
        const inst = $el.data('customDdInstance');
        if (inst) {
            if (Array.isArray(inst.selected)) {
                return inst.selected.filter(v => !!v).join(',');
            }
            if (inst.selected !== undefined && inst.selected !== null) {
                return String(inst.selected).trim();
            }
        }
        const val = $el.val();
        if (Array.isArray(val)) return val.filter(v => !!v).join(',');
        return (val || '').toString().trim();
    }

    function silentSetDropdownValue(id, value, text) {
        const $el = $('#' + id);
        if (!$el.length) return;
        state.isSilentDropdownUpdate = true;
        try {
            $el.val(value);
            const inst = $el.data('customDdInstance');
            if (inst && typeof inst.setSelected === 'function') {
                inst.setSelected(value);
            } else if (inst && typeof inst.setValue === 'function') {
                inst.setValue(value, text);
            } else if (typeof window.setCustomDropdownValue === 'function') {
                window.setCustomDropdownValue(id, value, text);
            }
        } finally {
            state.isSilentDropdownUpdate = false;
        }
    }

    function resolveAppUrl(url) {
        if (!url) return '';
        if (window.resolveUrl && typeof window.resolveUrl === 'function') {
            return window.resolveUrl(url);
        }
        return url;
    }

    function getUrls() {
        return (window.customerJobPortalConfig && window.customerJobPortalConfig.urls) || {};
    }

    function formatDateDDMMYYYY(dt) {
        return String(dt.getDate()).padStart(2, '0') + '/' +
            String(dt.getMonth() + 1).padStart(2, '0') + '/' +
            dt.getFullYear();
    }

    function formatDateYYYYMMDD(dt) {
        return dt.getFullYear() + '-' +
            String(dt.getMonth() + 1).padStart(2, '0') + '-' +
            String(dt.getDate()).padStart(2, '0');
    }

    // Supports both DD/MM/YYYY and YYYY-MM-DD (flatpickr underlying input value)
    function parseFlexibleDate(str) {
        if (!str) return null;
        const s = str.trim();
        let m = /^(\d{2})\/(\d{2})\/(\d{4})$/.exec(s);
        if (m) {
            const d = parseInt(m[1], 10), mo = parseInt(m[2], 10) - 1, y = parseInt(m[3], 10);
            const dt = new Date(y, mo, d);
            return (dt.getFullYear() === y && dt.getMonth() === mo && dt.getDate() === d) ? dt : null;
        }
        m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(s);
        if (m) {
            const y = parseInt(m[1], 10), mo = parseInt(m[2], 10) - 1, d = parseInt(m[3], 10);
            const dt = new Date(y, mo, d);
            return (dt.getFullYear() === y && dt.getMonth() === mo && dt.getDate() === d) ? dt : null;
        }
        return null;
    }

    function getDateInputDisplayValue(selector) {
        const raw = ($(selector).val() || '').trim();
        const dt = parseFlexibleDate(raw);
        return dt ? formatDateDDMMYYYY(dt) : raw;
    }

    function setDateInputValue(selector, dt) {
        const el = document.querySelector(selector);
        if (!el) return;
        if (el._flatpickr) {
            if (dt) el._flatpickr.setDate(dt, false);
            else el._flatpickr.clear(false);
        } else {
            $(el).val(dt ? formatDateDDMMYYYY(dt) : '');
        }
    }

    function applyQuickRange(rangeVal) {
        if (rangeVal === 'custom') return;
        if (!rangeVal) {
            state.isProgrammaticDateUpdate = true;
            setDateInputValue('#filterFromDate', null);
            setDateInputValue('#filterToDate', null);
            state.isProgrammaticDateUpdate = false;
            return;
        }
        const now = new Date();
        let from = new Date(now.getFullYear(), now.getMonth() - 3, now.getDate());
        let to = new Date(now.getFullYear(), now.getMonth(), now.getDate());

        if (rangeVal === 'today') {
            from = new Date(to);
        } else if (rangeVal === '7d') {
            from = new Date(to.getFullYear(), to.getMonth(), to.getDate() - 7);
        } else if (rangeVal === '30d') {
            from = new Date(to.getFullYear(), to.getMonth(), to.getDate() - 30);
        } else if (rangeVal === 'this_month') {
            from = new Date(to.getFullYear(), to.getMonth(), 1);
        } else if (rangeVal === 'last_month') {
            from = new Date(to.getFullYear(), to.getMonth() - 1, 1);
            to = new Date(to.getFullYear(), to.getMonth(), 0);
        } else if (rangeVal === '6m') {
            from = new Date(to.getFullYear(), to.getMonth() - 6, to.getDate());
        } else if (rangeVal === '1y') {
            from = new Date(to.getFullYear() - 1, to.getMonth(), to.getDate());
        }

        state.isProgrammaticDateUpdate = true;
        setDateInputValue('#filterFromDate', from);
        setDateInputValue('#filterToDate', to);
        state.isProgrammaticDateUpdate = false;
    }

    function getFilters() {
        return {
            FromDate: getDateInputDisplayValue('#filterFromDate'),
            ToDate: getDateInputDisplayValue('#filterToDate'),
            CustomerId: getDropdownValue('filterCustomerId'),
            JobNoPrefix: getDropdownValue('filterJobNoPrefix'),
            PortTypeId: getDropdownValue('filterPortTypeId'),
            ShipmentTypeId: getDropdownValue('filterShipmentTypeId'),
            ShipmentStatus: getDropdownValue('filterShipmentStatus') || 'Pending',
            Mode: state.mode,
            SearchTerm: ($('#filterSearchTerm').val() || '').trim(),
            PageNumber: state.pageNumber,
            PageSize: state.pageSize
        };
    }

    function setMode(mode) {
        state.mode = mode === 'Sea' ? 'Sea' : 'Air';
        if (state.mode === 'Sea') {
            $('#btnModeSea').removeClass('btn-outline-primary').addClass('btn-primary active');
            $('#btnModeAir').removeClass('btn-primary active').addClass('btn-outline-primary');
        } else {
            $('#btnModeAir').removeClass('btn-outline-primary').addClass('btn-primary active');
            $('#btnModeSea').removeClass('btn-primary active').addClass('btn-outline-primary');
        }
        renderHeader('#pendingJobsHead', state.mode);
    }

    function renderHeader(selector, mode) {
        const headers = mode === 'Sea' ? SEA_HEADERS : AIR_HEADERS;
        const ths = headers.map(h => `<th>${escapeHtml(h)}</th>`).join('');
        $(selector).html(`<tr>${ths}</tr>`);
    }

    function validateDates(filters) {
        const hasFrom = !!filters.FromDate;
        const hasTo = !!filters.ToDate;
        if (hasFrom !== hasTo) {
            notifyError('Please select both From Date and To Date.');
            return false;
        }
        if (hasFrom && hasTo) {
            const fDt = parseFlexibleDate(filters.FromDate);
            const tDt = parseFlexibleDate(filters.ToDate);
            if (!fDt || !tDt) {
                notifyError('Please enter valid dates in DD/MM/YYYY format.');
                return false;
            }
            if (fDt > tDt) {
                notifyError('From Date cannot be greater than To Date.');
                return false;
            }
        }
        return true;
    }

    function setLoading(loading) {
        state.isLoading = loading;
        if (loading) {
            $('#tableLoadingOverlay').css('display', 'flex');
        } else {
            $('#tableLoadingOverlay').hide();
        }
    }

    function notifyError(msg) {
        if (window.toastr) {
            toastr.error(msg);
        } else {
            console.error(msg);
        }
    }

    function escapeHtml(val) {
        if (val === null || val === undefined) return '';
        return $('<div>').text(String(val)).html();
    }

    function formatInvoiceValue(item) {
        if (item.invoiceValue === null || item.invoiceValue === undefined || item.invoiceValue === '') {
            return '';
        }
        const num = Number(item.invoiceValue);
        if (Number.isNaN(num)) return escapeHtml(item.invoiceValue);
        const sym = item.currencySymbol || '$';
        return escapeHtml(sym + ' ' + num.toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 }));
    }

    function getStatusBadgeHtml(status) {
        const s = (status || 'Pending').trim();
        const low = s.toLowerCase();
        let cls = 'cjp-badge-pending';
        if (low.indexOf('transit') >= 0) cls = 'cjp-badge-transit';
        else if (low.indexOf('deliver') >= 0) cls = 'cjp-badge-delivered';
        return `<span class="${cls}">${escapeHtml(s)}</span>`;
    }

    function buildRowHtml(item, mode) {
        if (mode === 'Sea') {
            return `
                <tr>
                    <td class="text-center">${escapeHtml(item.sl)}</td>
                    <td class="fw-semibold text-primary">${escapeHtml(item.jobNo)}</td>
                    <td>${escapeHtml(item.jobDate)}</td>
                    <td>${escapeHtml(item.expenseType)}</td>
                    <td>${escapeHtml(item.portName)}</td>
                    <td>${escapeHtml(item.docReceivedDate)}</td>
                    <td>${escapeHtml(item.invoiceNo)}</td>
                    <td class="text-end">${formatInvoiceValue(item)}</td>
                    <td class="wrap-col">${escapeHtml(item.containerPkgs)}</td>
                    <td>${escapeHtml(item.shipper)}</td>
                    <td>${escapeHtml(item.billNo)}</td>
                    <td>${escapeHtml(item.etdDate)}</td>
                    <td>${escapeHtml(item.finalIgmRecDt)}</td>
                    <td>${escapeHtml(item.shipArrivedDate)}</td>
                    <td>${escapeHtml(item.dischargeDate)}</td>
                    <td>${escapeHtml(item.docsBankSignDate)}</td>
                    <td>${escapeHtml(item.beNo)}</td>
                    <td>${escapeHtml(item.beDate)}</td>
                    <td>${escapeHtml(item.estimatedDeliveryDate)}</td>
                    <td>${escapeHtml(item.actualDeliveryDate)}</td>
                    <td class="text-center">${getStatusBadgeHtml(item.shipmentStatus)}</td>
                    <td class="wrap-col">${escapeHtml(item.remarks)}</td>
                    <td>${escapeHtml(item.term)}</td>
                    <td>${escapeHtml(item.vesselName)}</td>
                    <td>${escapeHtml(item.containerNo)}</td>
                    <td>${escapeHtml(item.freightForwarder)}</td>
                </tr>`;
        }

        return `
            <tr>
                <td class="text-center">${escapeHtml(item.sl)}</td>
                <td class="fw-semibold text-primary">${escapeHtml(item.jobNo)}</td>
                <td>${escapeHtml(item.jobDate)}</td>
                <td>${escapeHtml(item.expenseType)}</td>
                <td>${escapeHtml(item.portName)}</td>
                <td>${escapeHtml(item.docReceivedDate)}</td>
                <td>${escapeHtml(item.invoiceNo)}</td>
                <td class="text-end">${formatInvoiceValue(item)}</td>
                <td class="wrap-col">${escapeHtml(item.materialNamePkgsQty)}</td>
                <td>${escapeHtml(item.expressNameCountry)}</td>
                <td>${escapeHtml(item.lcNo)}</td>
                <td>${escapeHtml(item.hawbNo)}</td>
                <td>${escapeHtml(item.mawbNo)}</td>
                <td>${escapeHtml(item.etdDate)}</td>
                <td>${escapeHtml(item.flightActualDeliveryDate)}</td>
                <td>${escapeHtml(item.arrivalNoticeRcvdExpressDate)}</td>
                <td>${escapeHtml(item.beNo)}</td>
                <td>${escapeHtml(item.beDate)}</td>
                <td>${escapeHtml(item.actualDeliveryDate)}</td>
                <td class="text-center">${getStatusBadgeHtml(item.shipmentStatus)}</td>
                <td class="wrap-col">${escapeHtml(item.remarks)}</td>
            </tr>`;
    }

    function renderTable(items, mode) {
        const activeMode = mode || state.mode;
        renderHeader('#pendingJobsHead', activeMode);
        const colSpan = activeMode === 'Sea' ? SEA_HEADERS.length : AIR_HEADERS.length;
        const $tbody = $('#pendingJobsBody');
        if (!items || items.length === 0) {
            $tbody.html(`<tr><td colspan="${colSpan}" class="text-center text-muted py-4"><i class="fas fa-inbox me-2"></i>No pending job records found for the selected filters.</td></tr>`);
            return;
        }
        $tbody.html(items.map(i => buildRowHtml(i, activeMode)).join(''));
    }

    function renderPagination() {
        const total = state.totalCount;
        const page = state.pageNumber;
        const size = state.pageSize;
        const totalPages = state.totalPages;

        const start = total === 0 ? 0 : ((page - 1) * size) + 1;
        const end = Math.min(page * size, total);
        $('#paginationInfo').text(`Showing ${start} to ${end} of ${total.toLocaleString()} entries`);

        const $ul = $('#paginationControls');
        $ul.empty();
        if (totalPages <= 1) return;

        const addPageItem = (label, targetPage, disabled, active) => {
            const cls = ['page-item', disabled ? 'disabled' : '', active ? 'active' : ''].filter(Boolean).join(' ');
            const $li = $(`<li class="${cls}"><a class="page-link" href="#">${label}</a></li>`);
            if (!disabled && !active) {
                $li.find('a').on('click', function (e) {
                    e.preventDefault();
                    state.pageNumber = targetPage;
                    loadPendingJobs();
                });
            }
            $ul.append($li);
        };

        addPageItem('&laquo;', 1, page === 1, false);
        addPageItem('Prev', page - 1, page === 1, false);

        const startPage = Math.max(1, page - 2);
        const endPage = Math.min(totalPages, page + 2);
        for (let p = startPage; p <= endPage; p++) {
            addPageItem(String(p), p, false, p === page);
        }

        addPageItem('Next', page + 1, page >= totalPages, false);
        addPageItem('&raquo;', totalPages, page >= totalPages, false);
    }

    function loadPendingJobs() {
        const filters = getFilters();
        if (!validateDates(filters)) return;

        if (state.currentRequest && state.currentRequest.readyState !== 4) {
            state.currentRequest.abort();
        }

        setLoading(true);
        const url = resolveAppUrl(getUrls().getPendingJobs);

        state.currentRequest = $.ajax({
            url: url,
            type: 'POST',
            contentType: 'application/json',
            data: JSON.stringify(filters),
            success: function (res) {
                if (res && res.success) {
                    state.totalCount = res.totalCount || 0;
                    state.pageNumber = res.pageNumber || 1;
                    state.pageSize = res.pageSize || state.pageSize;
                    state.totalPages = res.totalPages || 0;
                    if (res.mode) setMode(res.mode);
                    renderTable(res.data || [], res.mode || state.mode);
                    renderPagination();
                } else {
                    notifyError((res && res.message) || 'Failed to load pending jobs.');
                }
            },
            error: function (xhr, status) {
                if (status === 'abort') return;
                const msg = (xhr.responseJSON && xhr.responseJSON.message) || 'Error loading pending jobs.';
                notifyError(msg);
            },
            complete: function () {
                setLoading(false);
                state.currentRequest = null;
            }
        });
    }

    function loadSummary() {
        const filters = getFilters();
        const url = resolveAppUrl(getUrls().getSummary);

        $.ajax({
            url: url,
            type: 'GET',
            data: {
                FromDate: filters.FromDate,
                ToDate: filters.ToDate,
                CustomerId: filters.CustomerId,
                PortTypeId: filters.PortTypeId,
                ShipmentTypeId: filters.ShipmentTypeId
            },
            success: function (res) {
                if (res && res.success && res.data) {
                    const s = res.data;
                    $('#statTotalJobs').text(Number(s.totalJobs || 0).toLocaleString());
                    $('#statPendingJobs').text(Number(s.pendingJobs || 0).toLocaleString());
                    $('#statTransitJobs').text(Number(s.inTransitJobs || 0).toLocaleString());
                    $('#statDeliveredJobs').text(Number(s.deliveredJobs || 0).toLocaleString());
                    $('#statPendingJobsSub').text(`${Number(s.pendingPercentage || 0).toFixed(1)}% of total`);
                    $('#statTransitJobsSub').text(`${Number(s.inTransitPercentage || 0).toFixed(1)}% of total`);
                    $('#statDeliveredJobsSub').text(`${Number(s.deliveredPercentage || 0).toFixed(1)}% of total`);
                }
            }
        });
    }

    function buildExportUrl(baseUrl) {
        const filters = getFilters();
        const qs = $.param({
            FromDate: filters.FromDate,
            ToDate: filters.ToDate,
            CustomerId: filters.CustomerId,
            JobNoPrefix: filters.JobNoPrefix,
            PortTypeId: filters.PortTypeId,
            ShipmentTypeId: filters.ShipmentTypeId,
            ShipmentStatus: filters.ShipmentStatus,
            Mode: filters.Mode,
            SearchTerm: filters.SearchTerm
        });
        return resolveAppUrl(baseUrl + '?' + qs);
    }

    function downloadExport(format) {
        const filters = getFilters();
        if (!validateDates(filters)) return;
        const base = format === 'PDF' ? getUrls().exportPdf : getUrls().exportExcel;
        window.location.href = buildExportUrl(base);
    }

    function openExportPreview() {
        const filters = getFilters();
        if (!validateDates(filters)) return;

        const format = $('#previewFormatSelect').val() || 'Excel';
        const modalEl = document.getElementById('exportPreviewModal');
        const modal = bootstrap.Modal.getOrCreateInstance(modalEl);
        modal.show();

        $('#previewLoading').show();
        $('#previewTableBody').empty();
        $('#previewAppliedFilters').empty();

        $.ajax({
            url: resolveAppUrl(getUrls().previewExport + '?format=' + encodeURIComponent(format)),
            type: 'POST',
            contentType: 'application/json',
            data: JSON.stringify(filters),
            success: function (res) {
                if (res && res.success && res.data) {
                    const d = res.data;
                    const mode = d.mode || state.mode;
                    renderHeader('#previewTableHead', mode);
                    $('#previewReportTitle').text(d.reportTitle || 'Pending Job Report');
                    $('#previewMetaInfo').text(`Generated: ${d.generatedAt} | Total Matching Records: ${d.totalRecords}`);

                    const badges = (d.appliedFilters || []).map(f =>
                        `<span class="badge bg-light text-dark border">${escapeHtml(f.label)}: ${escapeHtml(f.value)}</span>`
                    ).join('');
                    $('#previewAppliedFilters').html(badges);

                    const rows = d.previewRows || [];
                    const colSpan = mode === 'Sea' ? SEA_HEADERS.length : AIR_HEADERS.length;
                    if (rows.length === 0) {
                        $('#previewTableBody').html(`<tr><td colspan="${colSpan}" class="text-center text-muted py-3">No records to preview.</td></tr>`);
                    } else {
                        $('#previewTableBody').html(rows.map(r => buildRowHtml(r, mode)).join(''));
                    }
                } else {
                    notifyError((res && res.message) || 'Failed to load export preview.');
                }
            },
            error: function () {
                notifyError('Failed to load export preview.');
            },
            complete: function () {
                $('#previewLoading').hide();
            }
        });
    }

    function resetFilters() {
        silentSetDropdownValue('filterQuickRange', '3m', 'Last 3 Months');
        applyQuickRange('3m');
        silentSetDropdownValue('filterPortTypeId', '', 'Select PortType');
        silentSetDropdownValue('filterShipmentTypeId', '0001', 'Air Import');
        silentSetDropdownValue('filterShipmentStatus', 'Pending', 'Pending');
        silentSetDropdownValue('filterExportFormat', '', 'Select Exp. Format');
        $('#filterSearchTerm').val('');
        setMode('Air');
        state.pageNumber = 1;
        loadPendingJobs();
        loadSummary();
    }

    function bindEvents() {
        $('#filterQuickRange').on('change', function () {
            if (state.isSilentDropdownUpdate) return;
            const val = getDropdownValue('filterQuickRange');
            applyQuickRange(val);
            if (val !== 'custom') {
                state.pageNumber = 1;
                loadPendingJobs();
                loadSummary();
            }
        });

        $('#filterFromDate, #filterToDate').on('change', function () {
            if (state.isProgrammaticDateUpdate) return;
            silentSetDropdownValue('filterQuickRange', 'custom', 'Custom');
            state.pageNumber = 1;
            loadPendingJobs();
            loadSummary();
        });

        $('#filterShipmentTypeId').on('change', function () {
            if (state.isSilentDropdownUpdate) return;
            const val = getDropdownValue('filterShipmentTypeId');
            const text = ($('#filterShipmentTypeId option[value="' + val + '"]').text() || '').toLowerCase();
            if (text.indexOf('sea') >= 0) {
                setMode('Sea');
            } else {
                setMode('Air');
            }
        });

        // Auto-load on any dropdown change (no Apply Filter button needed)
        $('#filterPortTypeId, #filterShipmentTypeId, #filterShipmentStatus').on('change', function () {
            if (state.isSilentDropdownUpdate) return;
            state.pageNumber = 1;
            loadPendingJobs();
            loadSummary();
        });

        // Debounced live search
        $('#filterSearchTerm').on('input', function () {
            clearTimeout(state.searchTimer);
            state.searchTimer = setTimeout(function () {
                state.pageNumber = 1;
                loadPendingJobs();
            }, 300);
        });

        // Single Export dropdown triggers immediately on select
        $('#filterExportFormat').on('change', function () {
            if (state.isSilentDropdownUpdate) return;
            const fmt = getDropdownValue('filterExportFormat');
            if (!fmt) return;
            if (fmt === 'Preview') {
                openExportPreview();
            } else if (fmt === 'Excel' || fmt === 'PDF') {
                downloadExport(fmt);
            }
            silentSetDropdownValue('filterExportFormat', '', 'Select Exp. Format');
        });

        $('#pageSizeSelect').on('change', function () {
            state.pageSize = parseInt($(this).val(), 10) || 10;
            state.pageNumber = 1;
            loadPendingJobs();
        });

        $('#btnResetFilter').on('click', resetFilters);
        $('#btnPreviewDownload').on('click', function () {
            downloadExport($('#previewFormatSelect').val() || 'Excel');
        });
    }

    $(document).ready(function () {
        renderHeader('#pendingJobsHead', state.mode);
        applyQuickRange('3m');
        bindEvents();
        loadPendingJobs();
    });

})(jQuery);
