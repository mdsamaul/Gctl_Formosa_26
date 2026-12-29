$(document).ready(function () {

    //#region Select 2

    const initializeSelect = () => {
        $(".create-modify-dateshow").addClass('d-none').removeClass('d-flex');
    };

    initializeSelect();

    //#endregion

    //#region Populate TopTable

    let isSyncingFilters = false;
    window._djeSelectedBottomJobNo = '';

    function formatIsoDate(date) {
        const y = date.getFullYear();
        const m = String(date.getMonth() + 1).padStart(2, '0');
        const d = String(date.getDate()).padStart(2, '0');
        return `${y}-${m}-${d}`;
    }

    function normalizeDateString(raw) {
        const s = String(raw || '').trim();
        if (!s) return '';
        const ymd = s.match(/^(\d{4})-(\d{1,2})-(\d{1,2})/);
        if (ymd) {
            return `${ymd[1]}-${ymd[2].padStart(2, '0')}-${ymd[3].padStart(2, '0')}`;
        }
        const dmy = s.match(/^(\d{1,2})[\/\-](\d{1,2})[\/\-](\d{4})/);
        if (dmy) {
            return `${dmy[3]}-${dmy[2].padStart(2, '0')}-${dmy[1].padStart(2, '0')}`;
        }
        return s;
    }

    function getDateFilterValue(selector) {
        const el = document.querySelector(selector);
        if (!el) return '';
        const fp = $(el).data('customFpInstance') || el._flatpickr;
        if (fp && fp.selectedDates && fp.selectedDates.length > 0) {
            return formatIsoDate(fp.selectedDates[0]);
        }
        if (window.custom_Datepicker && typeof window.custom_Datepicker.getValue === 'function') {
            const v = window.custom_Datepicker.getValue(selector);
            if (v) return normalizeDateString(v);
        }
        return normalizeDateString(el.value);
    }

    function setDateFilterValue(selector, isoDate) {
        const val = isoDate || '';
        const $el = $(selector);
        if (!$el.length) return;
        const el = $el[0];
        const fp = $el.data('customFpInstance') || el._flatpickr;
        if (fp && typeof fp.setDate === 'function') {
            fp.setDate(val || null, false);
        } else if (typeof setDate === 'function') {
            setDate(selector, val, false);
        }
        $el.val(val);
    }

    function computeQuickRange(rangeKey) {
        const today = new Date();
        today.setHours(0, 0, 0, 0);

        switch (rangeKey) {
            case 'thisMonth': {
                const from = new Date(today.getFullYear(), today.getMonth(), 1);
                return { from: formatIsoDate(from), to: formatIsoDate(today) };
            }
            case 'last7': {
                const from = new Date(today);
                from.setDate(today.getDate() - 6);
                return { from: formatIsoDate(from), to: formatIsoDate(today) };
            }
            case 'last30': {
                const from = new Date(today);
                from.setDate(today.getDate() - 29);
                return { from: formatIsoDate(from), to: formatIsoDate(today) };
            }
            case 'last90': {
                const from = new Date(today);
                from.setMonth(today.getMonth() - 3);
                return { from: formatIsoDate(from), to: formatIsoDate(today) };
            }
            case 'fytd': {
                let fiscalYear = today.getFullYear();
                if (today.getMonth() < 6) fiscalYear -= 1;
                const fiscalStart = new Date(fiscalYear, 6, 1);
                return { from: formatIsoDate(fiscalStart), to: formatIsoDate(today) };
            }
            case 'lastYear': {
                const from = new Date(today.getFullYear() - 1, 0, 1);
                const to = new Date(today.getFullYear() - 1, 11, 31);
                return { from: formatIsoDate(from), to: formatIsoDate(to) };
            }
            case 'all':
                return { from: '', to: '' };
            case 'custom':
            default:
                return null;
        }
    }

    function setSelectValue(selector, val) {
        const $el = $(selector);
        if (!$el.length) return;
        $el.val(val);
        if ($el.hasClass('select2-hidden-accessible')) {
            $el.trigger('change.select2');
        }
    }

    function applyTopQuickRange(rangeKey) {
        const range = computeQuickRange(rangeKey);
        if (!range) return;
        isSyncingFilters = true;
        try {
            setDateFilterValue('#dateFrom', range.from);
            setDateFilterValue('#dateTo', range.to);
            setDateFilterValue('#dateFromSm', range.from);
            setDateFilterValue('#dateToSm', range.to);
            setSelectValue('#quickRangeFilter', rangeKey);
            setSelectValue('#quickRangeFilterSm', rangeKey);
        } finally {
            isSyncingFilters = false;
        }
    }

    function applyBottomQuickRange(rangeKey) {
        const range = computeQuickRange(rangeKey);
        if (!range) return;
        isSyncingFilters = true;
        try {
            setDateFilterValue('#dateLoadGridFrom', range.from);
            setDateFilterValue('#dateLoadGridTo', range.to);
            setSelectValue('#statusQuickRangeFilter', rangeKey);
        } finally {
            isSyncingFilters = false;
        }
    }

    function getFilters(isBottomGrid = false) {
        if (isBottomGrid) {
            const filters = {
                customerCode: $('#customerLoadGridFilter').val() || '',
                fromDate: getDateFilterValue('#dateLoadGridFrom'),
                toDate: getDateFilterValue('#dateLoadGridTo'),
                jobNo: window._djeSelectedBottomJobNo || ''
            };
            if ($('#statusSearchInput').length) {
                filters.searchTerm = $('#statusSearchInput').val();
            }
            return filters;
        }

        const isSmallVisible = $('.sm-topshow').is(':visible');
        const customerVal = (isSmallVisible ? $('#customerFilterSm').val() : $('#customerFilter').val()) || '';
        const shipmentVal = (isSmallVisible ? $('#shipmentModeFilterSm').val() : $('#shipmentModeFilter').val()) || '';
        const dateFromVal = isSmallVisible ? getDateFilterValue('#dateFromSm') : getDateFilterValue('#dateFrom');
        const dateToVal = isSmallVisible ? getDateFilterValue('#dateToSm') : getDateFilterValue('#dateTo');

        const filters = {
            customerId: customerVal,
            shipmentMode: shipmentVal,
            dateFrom: dateFromVal,
            dateTo: dateToVal
        };
        if ($('#searchInput').length) {
            filters.searchTerm = $('#searchInput').val();
        }
        return filters;
    }

    // Apply 3-month default quick range before initializing grids
    applyTopQuickRange('last90');
    applyBottomQuickRange('last90');

    var topGrid = $.gctlGrid.initFromModel({
        gridId: "JobSettingsTable",
        ajaxData: function (d) {
            $.extend(d, getFilters(false));
        }
    });
    window._djeTopGrid = topGrid;

    function syncFiltersFromLarge() {
        isSyncingFilters = true;
        try {
            setSelectValue('#customerFilterSm', $('#customerFilter').val());
            setSelectValue('#shipmentModeFilterSm', $('#shipmentModeFilter').val());
            setSelectValue('#quickRangeFilterSm', $('#quickRangeFilter').val());
            setDateFilterValue('#dateFromSm', getDateFilterValue('#dateFrom'));
            setDateFilterValue('#dateToSm', getDateFilterValue('#dateTo'));
        } finally {
            isSyncingFilters = false;
        }
    }

    function syncFiltersFromSmall() {
        isSyncingFilters = true;
        try {
            setSelectValue('#customerFilter', $('#customerFilterSm').val());
            setSelectValue('#shipmentModeFilter', $('#shipmentModeFilterSm').val());
            setSelectValue('#quickRangeFilter', $('#quickRangeFilterSm').val());
            setDateFilterValue('#dateFrom', getDateFilterValue('#dateFromSm'));
            setDateFilterValue('#dateTo', getDateFilterValue('#dateToSm'));
        } finally {
            isSyncingFilters = false;
        }
    }

    $(document).on('change', '#customerFilter, #shipmentModeFilter', function () {
        if (isSyncingFilters) return;
        syncFiltersFromLarge();
        topGrid.ajax.reload();
    });

    $(document).on('change', '#customerFilterSm, #shipmentModeFilterSm', function () {
        if (isSyncingFilters) return;
        syncFiltersFromSmall();
        topGrid.ajax.reload();
    });

    $(document).on('change', '#dateFrom, #dateTo', function () {
        if (isSyncingFilters) return;
        isSyncingFilters = true;
        setSelectValue('#quickRangeFilter', 'custom');
        isSyncingFilters = false;
        syncFiltersFromLarge();
        topGrid.ajax.reload();
    });

    $(document).on('change', '#dateFromSm, #dateToSm', function () {
        if (isSyncingFilters) return;
        isSyncingFilters = true;
        setSelectValue('#quickRangeFilterSm', 'custom');
        isSyncingFilters = false;
        syncFiltersFromSmall();
        topGrid.ajax.reload();
    });

    $(document).on('change', '#quickRangeFilter, #quickRangeFilterSm', function () {
        if (isSyncingFilters) return;
        const rangeKey = $(this).val();
        applyTopQuickRange(rangeKey);
        topGrid.ajax.reload();
    });

    let searchTimer;
    $(document).on('keyup', '#searchInput', function () {
        clearTimeout(searchTimer);
        searchTimer = setTimeout(function () {
            topGrid.ajax.reload();
        }, 300);
    });

    //#endregion

    //#region On click populate Form

    function formatTopGridDate(val) {
        if (!val) return '';
        const s = String(val).trim();
        const ymd = s.match(/^(\d{4})-(\d{1,2})-(\d{1,2})/);
        if (ymd) {
            return `${ymd[3].padStart(2, '0')}/${ymd[2].padStart(2, '0')}/${ymd[1]}`;
        }
        return s;
    }

    function escapeHtmlTopGrid(v) {
        return String(v || '')
            .replace(/&/g, '&amp;')
            .replace(/</g, '&lt;')
            .replace(/>/g, '&gt;')
            .replace(/"/g, '&quot;');
    }

    function showOnlySelectedJobInTopGrid(d) {
        if (!d) return;
        const $tbody = $('#JobSettingsTable tbody');
        if (!$tbody.length) return;

        const jobId = d.id || '';
        const jobNo = d.jobNo || $('#jobNo').val() || '';
        const shipModeText = $('#shipmentModeId').val() ? $('#shipmentModeId option:selected').text().trim() : '';
        const shipMode = shipModeText || d.shipmentMode || '';
        const jobDate = formatTopGridDate(d.jobDate || $('#jobDate').val());
        const custText = $('#customerId').val() ? $('#customerId option:selected').text().trim() : '';
        const custName = custText || d.customerName || '';
        const docRec = formatTopGridDate(d.docReceivedDateFormatted || d.customerAddress || $('#docsReceivedDate').val());

        const rowHtml = `<tr style="background-color:#eff6ff; color:#0f172a;">
            <td class="text-start text-nowrap" style="color:#0f172a !important;">
                <a href="javascript:void(0)" class="job-detail-link fw-semibold" data-id="${escapeHtmlTopGrid(jobId)}">${escapeHtmlTopGrid(jobNo)}</a>
            </td>
            <td class="text-start" style="color:#0f172a !important;">${escapeHtmlTopGrid(shipMode)}</td>
            <td class="text-center" style="color:#0f172a !important;">${escapeHtmlTopGrid(jobDate)}</td>
            <td class="text-start" style="color:#0f172a !important;">${escapeHtmlTopGrid(custName)}</td>
            <td class="text-center" style="color:#0f172a !important;">${escapeHtmlTopGrid(docRec)}</td>
        </tr>`;

        $tbody.html(rowHtml);
        $('#JobSettingsTable_info').text('Showing 1 to 1 of 1 entries (Selected)');
    }

    $(document).on('click', '.job-detail-link, .btn-view-job', function (e) {
        e.preventDefault();
        const jobId = $(this).data('id');

        $.ajax({
            url: '/DailyJobUpdateEntry/GetJobDetail',
            type: 'GET',
            data: { id: jobId },
            success: function (data) {
                clearForm();
                populateForm(data);
                window._djeSelectedBottomJobNo = data.jobNo || '';
                bottomGrid.ajax.reload();
                loadJobTimeline(data.jobNo);
            },
            error: function (xhr) {
                const msg = (xhr.responseJSON && xhr.responseJSON.message) ? xhr.responseJSON.message : ('Error loading job details (' + xhr.status + ')');
                toastr.warning(msg);
            }
        });
    });

    //#endregion

    //#region nicher table

    var bottomGrid = $.gctlGrid.initFromModel({
        gridId: "JobStatusTable",
        ajaxData: function (d) {
            $.extend(d, getFilters(true));
        }
    });
    window._djeBottomGrid = bottomGrid;

    $(document).on('change', '#customerLoadGridFilter', function () {
        if (isSyncingFilters) return;
        bottomGrid.ajax.reload();
    });

    $(document).on('change', '#dateLoadGridFrom, #dateLoadGridTo', function () {
        if (isSyncingFilters) return;
        isSyncingFilters = true;
        setSelectValue('#statusQuickRangeFilter', 'custom');
        isSyncingFilters = false;
        bottomGrid.ajax.reload();
    });

    $(document).on('change', '#statusQuickRangeFilter', function () {
        if (isSyncingFilters) return;
        const rangeKey = $(this).val();
        applyBottomQuickRange(rangeKey);
        bottomGrid.ajax.reload();
    });

    let statusSearchTimer;
    $(document).on('keyup', '#statusSearchInput', function () {
        clearTimeout(statusSearchTimer);
        statusSearchTimer = setTimeout(function () {
            bottomGrid.ajax.reload();
        }, 300);
    });

    // Bottom grid JobNo click-to-populate (delegated)
    $(document).on('click', '#JobStatusTable .job-no-link', function (e) {
        e.preventDefault();
        const jobNo = $(this).data('jobno') || $(this).data('job-no') || $(this).text().trim();
        const id = $(this).data('id');

        $.ajax({
            url: '/DailyJobUpdateEntry/GetJobDetails',
            type: 'GET',
            data: { jobNo: jobNo, id: id },
            success: function (response) {
                clearForm();
                if (response && response.jobTop) {
                    populateForm(response.jobTop);
                    showOnlySelectedJobInTopGrid(response.jobTop);
                }
                if (response && response.jobBottom) {
                    populateBottomForm(response.jobBottom);
                }
                window._djeSelectedBottomJobNo = jobNo || '';
                bottomGrid.ajax.reload();
                $('#isEditHidden').prop('checked', true);
                loadJobTimeline(jobNo);
            },
            error: function (xhr) {
                const msg = (xhr.responseJSON && xhr.responseJSON.message) ? xhr.responseJSON.message : ('Error loading job details (' + xhr.status + ')');
                toastr.warning(msg);
            }
        });
    });

    $('#deleteBtn').on('click', function (e) {
        e.preventDefault();

        const checkedIds = $('#JobStatusTable tbody .form-check-input:checked').map(function () {
            return $(this).val();
        }).get();

        if (checkedIds.length === 0) {
            toastr.warning('Please select at least one record to delete');
            return;
        }

        if (confirm('Are you sure you want to delete ' + checkedIds.length + ' record(s)?')) {
            $.ajax({
                url: '/DailyJobUpdateEntry/DeleteJobs',
                type: 'POST',
                contentType: 'application/json',
                data: JSON.stringify({ ids: checkedIds }),
                headers: {
                    'RequestVerificationToken': $('input[name="__RequestVerificationToken"]').val()
                },
                success: function (response) {
                    if (response.success) {
                        toastr.success(response.message || 'Records deleted successfully');
                        bottomGrid.ajax.reload();
                    } else {
                        toastr.error(response.message || 'Error deleting records');
                    }
                },
                error: function (xhr) {
                    if (xhr.status === 403) {
                        try {
                            const resp = JSON.parse(xhr.responseText);
                            toastr.error(resp.message || 'You do not have permission to perform this action');
                        } catch (e) {
                            toastr.error('You do not have permission to perform this action');
                        }
                    } else {
                        toastr.error('Error occurred while deleting records');
                    }
                }
            });
        }
    });

    //#endregion

    //#region Submit

    function clearValidationErrors() {
        $('#shipmentForm .is-invalid').removeClass('is-invalid');
        $('#shipmentForm .custom-dd-wrapper.border-danger').removeClass('border-danger');
        $('#shipmentForm .field-validation').text('');
    }

    function showValidationErrors(errors) {
        if (!errors || typeof errors !== 'object') return;
        const fieldMap = {
            ETADeliveryDate: '#etaDeliveryDate',
            ActualDeliveryDate: '#actualDeliveryDate',
            UnstuffingDate: '#unstuffingDate',
            PlaceOfLoadingID: '#placeOfLoadingId',
            ETDDate: '#etdDate',
            ShedYardID: '#shedYardId',
            FreightChargeID: '#freightChargeId',
            ShipmentStatus: '#shipmentStatus',
            Date: '#dateField',
            Time: '#timeField',
            UpdateRemarks: '#updateRemarks',
            JobNo: '#jobNo'
        };

        let firstTarget = null;
        Object.keys(errors).forEach(function (key) {
            const msg = errors[key];
            const selector = fieldMap[key] || ('#' + key.charAt(0).toLowerCase() + key.slice(1));
            const $el = $(selector);
            if ($el.length) {
                $el.addClass('is-invalid');
                const dd = $el.data('customDdInstance');
                if (dd && dd.$wrapper) {
                    dd.$wrapper.addClass('border-danger');
                    if (dd.$input) dd.$input.addClass('is-invalid');
                }
                const $errSpan = $(selector + '-error');
                if ($errSpan.length) $errSpan.text(msg);
                if (!firstTarget) firstTarget = dd && dd.$input ? dd.$input : $el;
            }
        });

        if (firstTarget && firstTarget.length) {
            firstTarget[0].scrollIntoView({ behavior: 'smooth', block: 'center' });
            firstTarget.trigger('focus');
        }
    }

    window._djeTimeManuallyEdited = false;
    $(document).on('change input', '#timeField', function () {
        window._djeTimeManuallyEdited = true;
    });

    $('.saveBtn').on('click', function (e) {
        e.preventDefault();
        clearValidationErrors();

        $('#timeField').prop('disabled', false);
        if (!$('#isEditHidden').is(':checked') && !window._djeTimeManuallyEdited) {
            setTime('#timeField', new Date().toTimeString().split(' ')[0], false);
        }

        var formData = $('#shipmentForm').serialize();

        $.ajax({
            url: $('#shipmentForm').attr('action'),
            type: $('#shipmentForm').attr('method'),
            data: formData,
            success: function (response) {
                if (response.success) {
                    clearForm();
                    statusCurrentPage = 1;
                    toastr.success(response.message || "Shipment saved successfully!");
                    topGrid.ajax.reload();
                    bottomGrid.ajax.reload();
                }
                else {
                    if (response.errors) {
                        showValidationErrors(response.errors);
                    }
                    toastr.warning(response.message || "Shipment not saved!");
                }
            },
            error: function (xhr, status, error) {
                console.error(error);
                toastr.warning("Error occurred while saving shipment.");
            }
        });
    });

    //#endregion

});

$('#clearBtn').on('click', function (e) {
    e.preventDefault();
    clearForm();
    if (window._djeTopGrid) {
        window._djeTopGrid.ajax.reload();
    }
    if (window._djeBottomGrid) {
        window._djeBottomGrid.ajax.reload();
    }
});

//#region Clr
function clearForm() {
    window._djeSelectedBottomJobNo = '';

    setSelect('#shipmentModeId', '', false);
    $('#isCustomJobNo').prop('checked', false);
    setField('#jobNo', '', false);
    setField('#customerAddress', '', false);
    setField('#jobNoHidden', '', false);
    setDate('#jobDate', '', false);
    setSelect('#customerId', '', false);
    setField('#customerDeliveryAddress', '', false);
    setSelect('#portId', '', false);
    setSelect('#lcUnitId', '', false);
    setDate('#docsReceivedDate', '', false);
    setField('#lcExpNo', '', false);
    setField('#lcValue', '', false);
    setField('#ipEpNo', '', false);
    setDate('#ipDate', '', false);
    setSelect('#importerId', '', false);
    setField('#invoiceNo', '', false);
    setDate('#invoiceDate', '', false);
    setField('#blNo', '', false);
    setDate('#blDate', '', false);
    setField('#beNo', '', false);
    setDate('#beDate', '', false);
    setField('#containerNo', '', false);
    setField('#containerSize', '', false);
    setField('#lcaNo', '', false);
    setDate('#dischargeDate', '', false);
    setSelect('#quantityUnitId', '', false)
    setSelect('#weightUnitId', '', false);
    setSelect('#forwarderId', '', false);
    setField('#materialDescription', '', false);
    setField('#quantity', '', false);
    setField('#weight', '', false);
    setField('#vesselRottNo', '', false);
    setField('#updateRemarks', '', false);
    setDate('#etaDeliveryDate', '', false);
    setDate('#actualDeliveryDate', '', false);
    setDate('#unstuffingDate', '', false);
    setDate('#etdDate', '', false);
    setDate('#dateField', '', false);
    setSelect('#placeOfLoadingId', '', false);
    setSelect('#shedYardId', '', false);
    setSelect('#freightChargeId', '', false);
    setSelect('#shipmentStatus', '', false);
    resetShipmentStatusDropdown();
    setField('#creationDate', '', false);
    setField('#updatedDate', '', false);
    setField('#autoId', '0', false);
    window._djeTimeManuallyEdited = false;
    setTime('#timeField', new Date().toTimeString().split(' ')[0], false);
    $('.create-modify-dateshow').addClass('d-none');
    $('#timelineCard').addClass('d-none');
    $('#shipmentTimeline').html('<div class="timeline-line" id="timelineProgressLine" style="width: 0%;"></div>');
}
//#endregion

//#region Function to populate the form with data
function populateBottomForm(data) {
    if (!data) return;
    if (data.etaDeliveryDate) {
        setDate('#etaDeliveryDate', data.etaDeliveryDate.split('T')[0]);
    }
    if (data.actualDeliveryDate) {
        setDate('#actualDeliveryDate', data.actualDeliveryDate.split('T')[0]);
    }
    if (data.unstuffingDate) {
        setDate('#unstuffingDate', data.unstuffingDate.split('T')[0]);
    }
    if (data.etdDate) {
        setDate('#etdDate', data.etdDate.split('T')[0]);
    }
    if (data.date) {
        setDate('#dateField', data.date.split('T')[0]);
    }
    if (data.time) {
        const formattedTime = formatTimeToAMPM(data.time);
        setTime('#timeField', formattedTime);
    }

    if (data.placeOfLoadingID) {
        setSelect('#placeOfLoadingId', data.placeOfLoadingID);
    }
    if (data.shedYardID) {
        setSelect('#shedYardId', data.shedYardID);
    }
    if (data.freightChargeID) {
        setSelect('#freightChargeId', data.freightChargeID);
    }

    if (data.shipmentStatus) {
        setSelect('#shipmentStatus', data.shipmentStatus);
    }
    setField('#updateRemarks', data.updateRemarks || '', false);

    if (data.autoId) {
        setField('#autoId', data.autoId);
    }
    setField('#creationDate', data.createdAt || '', true);
    setField('#updatedDate', data.updatedAt || '', true);
    if (data.createdAt || data.updatedAt) {
        $('.create-modify-dateshow').removeClass('d-none').each(function () {
            if ($(this).hasClass('d-flex') === false && $(this).find('label').length) {
                $(this).addClass('d-flex');
            }
        });
    } else {
        $('.create-modify-dateshow').addClass('d-none');
    }
}
function formatTimeToAMPM(timeString) {
    // timeString format: "HH:mm:ss"
    const [hour, minute, second] = timeString.split(':');
    let hourNum = parseInt(hour);
    const ampm = hourNum >= 12 ? 'PM' : 'AM';
    hourNum = hourNum % 12;
    if (hourNum === 0) hourNum = 12;

    return `${String(hourNum).padStart(2, '0')}:${minute}:${second} ${ampm}`;
}

function updateShipmentTimeline(jobStatuses) {
    // jobStatuses = array of status objects with status code and datetime

    const statusMap = {
        '01': '#status01-date',
        '02': '#status02-date',
        '03': '#status03-date',
        '04': '#status04-date',
        '05': '#status05-date',
        '06': '#status06-date',
        '07': '#status07-date'
    };

    // Clear all dates first
    Object.values(statusMap).forEach(selector => {
        $(selector).text('-');
    });

    // Update with actual data
    jobStatuses.forEach(status => {
        const selector = statusMap[status.code];
        if (selector) {
            const dateTime = formatDateTimeToDDMMYYYYHHMMSS(status.dateTime);
            $(selector).text(dateTime);
        }
    });

    // Update timeline item states
    updateTimelineStates(jobStatuses);
}

function updateTimelineStates(jobStatuses) {
    const timelineItems = $('.timeline-item');
    let latestStatusCode = '00';

    if (jobStatuses.length > 0) {
        latestStatusCode = jobStatuses[jobStatuses.length - 1].code;
    }

    timelineItems.each(function (index) {
        const statusCode = String(index + 1).padStart(2, '0');
        const $item = $(this);

        if (parseInt(statusCode) < parseInt(latestStatusCode)) {
            $item.removeClass('active pending').addClass('completed');
        } else if (statusCode === latestStatusCode) {
            $item.removeClass('completed pending').addClass('active');
        } else {
            $item.removeClass('completed active').addClass('pending');
        }
    });
}
function loadJobTimeline(jobNo) {

    if (!jobNo) {
        $('#timelineCard').addClass('d-none');
        $('#shipmentTimeline').html('<div class="timeline-line" id="timelineProgressLine" style="width: 0%;"></div>');
        resetShipmentStatusDropdown();
        return;
    }

    $.ajax({
        url: '/DailyJobUpdateEntry/GetJobTimeline',
        type: 'GET',
        data: { jobNo: jobNo },
        success: function (data) {
            renderTimeline(data);
            updateShipmentStatusDropdownFromTimeline(data);
            $('#timelineCard').removeClass('d-none');
        },
        error: function () {
            $('#timelineCard').addClass('d-none');
            resetShipmentStatusDropdown();
        }
    });
}

let baseShipmentStatusItems = null;

function getBaseShipmentStatusItems() {
    if (baseShipmentStatusItems) return baseShipmentStatusItems;
    const $sel = $('#shipmentStatus');
    if (!$sel.length) return [];
    const instance = $sel.data('customDdInstance');
    if (instance && Array.isArray(instance.data) && instance.data.length) {
        baseShipmentStatusItems = instance.data.map(function (i) {
            return { id: String(i.id), text: i.text };
        });
    } else {
        baseShipmentStatusItems = [];
        $sel.find('option').each(function () {
            const val = $(this).val();
            if (val !== '' && val != null) {
                baseShipmentStatusItems.push({ id: String(val), text: $(this).text() });
            }
        });
    }
    return baseShipmentStatusItems;
}

function updateShipmentStatusDropdownFromTimeline(steps) {
    const baseItems = getBaseShipmentStatusItems();
    if (!baseItems.length) return;

    const allowedSet = new Set();
    const completedSet = new Set();
    (steps || []).forEach(function (step) {
        if (step && step.stepId) {
            allowedSet.add(String(step.stepId));
            if (step.state === 'completed' || step.state === 'active') {
                completedSet.add(String(step.stepId));
            }
        }
    });

    const isEditing = $('#isEditHidden').is(':checked');
    const currentVal = String($('#shipmentStatus').val() || '');

    const filteredItems = allowedSet.size > 0
        ? baseItems.filter(function (item) { return allowedSet.has(item.id); })
        : baseItems;

    const updatedItems = filteredItems.map(function (item) {
        const isDone = completedSet.has(item.id);
        const keepEditable = isEditing && currentVal === item.id;
        return {
            id: item.id,
            text: item.text,
            disabled: isDone && !keepEditable,
            completed: isDone,
            badge: isDone ? '✓' : ''
        };
    });

    const isCurrentAllowed = allowedSet.size === 0 || allowedSet.has(currentVal);
    const nextVal = (!isCurrentAllowed || (!isEditing && completedSet.has(currentVal))) ? '' : currentVal;
    setSelect('#shipmentStatus', nextVal, false, updatedItems);
}

function resetShipmentStatusDropdown() {
    const baseItems = getBaseShipmentStatusItems();
    if (!baseItems.length) return;
    const cleanItems = baseItems.map(function (item) {
        return { id: item.id, text: item.text, disabled: false, completed: false, badge: '' };
    });
    setSelect('#shipmentStatus', '', false, cleanItems);
}
function renderTimeline(steps) {
    const iconMap = {
        completed: 'fas fa-check',
        active: 'fas fa-check',
        pending: 'fas fa-box'
    };

    let html = '';

    steps.forEach((step, index) => {
        const icon = iconMap[step.state] || 'fas fa-box';
        const delay = index * 0.15;
        const safeTitle = String(step.title || '').replace(/</g, '&lt;').replace(/>/g, '&gt;');
        const safeRemarks = step.remarks ? String(step.remarks).replace(/</g, '&lt;').replace(/>/g, '&gt;') : '';
        html += `<div class="timeline-item ${step.state}" style="--delay:${delay}s">
            <div class="timeline-marker"><i class="${icon}"></i></div>
            <h6>${safeTitle}</h6>`;
        if (safeRemarks) {
            html += `<div class="timeline-remarks text-primary fw-semibold" style="font-size: 11px; line-height: 1.25;">${safeRemarks}</div>`;
        }
        html += step.dateText
            ? `<small class="timeline-date">${step.dateText}</small>`
            : `<small class="timeline-date">&nbsp;</small>`;
        html += `</div>`;
    });

    $('#shipmentTimeline').html(html);
}
function populateForm(data) {
    setSelect('#shipmentModeId', data.shipmentModeId, true);
    $('#isCustomJobNo').prop('checked', data.isCustomJobNo || false).prop('disabled', true);
    setField('#jobNo', data.jobNo || '', true);
    setField('#customerAddress', data.customerAddress || '', true);
    setField('#jobNoHidden', data.jobNo || '', true);
    setDate('#jobDate', data.jobDate || '', true);
    setDate('#lcDate', data.lcDate || '', true);
    setSelect('#customerId', data.customerId, true);
    setField('#customerDeliveryAddress', data.customerDeliveryAddress || '', true);
    setSelect('#portId', data.portId, true);
    setSelect('#lcUnitId', data.lcUnitId || '', true);
    setDate('#docsReceivedDate', data.docsReceivedDate || data.docReceivedDate || '', true);
    setField('#lcExpNo', data.lcExpNo || '', true);
    setField('#lcValue', data.lcValue || '', true);
    setField('#ipEpNo', data.ipEpNo || '', true);
    setDate('#ipDate', data.ipDate || '', true);
    setSelect('#importerId', data.importerId, true);
    setField('#invoiceNo', data.invoiceNo || '', true);
    setDate('#invoiceDate', data.invoiceDate || '', true);
    setField('#blNo', data.blNo || '', true);
    setDate('#blDate', data.blDate || '', true);
    setField('#beNo', data.beNo || '', true);
    setDate('#beDate', data.beDate || '', true);
    setField('#containerNo', data.containerNo || '', true);
    setField('#containerSize', data.containerSize || '', true);
    setField('#lcaNo', data.lcaNo || '', true);
    setDate('#dischargeDate', data.dischargeDate || '', true);
    setSelect('#quantityUnitId', data.quantityUnitId, true);
    setSelect('#weightUnitId', data.weightUnitId, true);
    setSelect('#forwarderId', data.forwarderId, true);
    setField('#materialDescription', data.materialDescription || '', true);
    setField('#quantity', data.quantity || '', true);
    setField('#weight', data.weight || '', true);
    setField('#vesselRottNo', data.vesselRottNo || '', true);
    setField('#remarks', data.remarks || '', true);

}
//#endregion