//#region Global Veriable
let serviceTypeChoice = null;
let accountHeadChoice = null;
let customerChoice = null;
let shipmentModeChoice = null;
let currencyChoice = null;
//#endregion

//#region Requisition Current Date
let reqDatePicker = null; // global

function RequisitionDate() {
    reqDatePicker = flatpickr("#RequisitionDate", {
        dateFormat: "d-m-Y",
        allowInput: true,
        altInput: true,
        altFormat: "d-m-Y",
        locale: {
            firstDayOfWeek: 5
        },
        defaultDate: new Date() // today
    });
}

//#endregion

//#region Dropdown Init with Choice.js
function InitDropdown(url, selector, placeholder, callback, method) {

    $.ajax({
        url: url,
        type: method || 'GET',
        success: function (response) {
            let select = $(selector);
            let isMultiple = select.prop('multiple') || select.hasClass('custom-select-multi');
            select.empty();
            if (!isMultiple && placeholder) {
                select.append(`<option value="">${placeholder}</option>`);
            }

            let dataList = Array.isArray(response) ? response : (response && Array.isArray(response.data) ? response.data : []);

            if (Array.isArray(dataList)) {
                dataList.forEach(function (item) {
                    if (item === null || item === undefined) return;
                    let val = item.value ?? item.Value ?? item.code ?? item.Code ?? item.id ?? item.Id ?? item;
                    let txt = item.text ?? item.Text ?? item.name ?? item.Name ?? item;
                    select.append(`<option value="${val}">${txt}</option>`);
                });
            }

            let id = select.attr('id');
            if (id && window.reinitCustomDropdownById) {
                window.reinitCustomDropdownById(id);
            }

            if (callback) callback();
        }
    });
}
//#endregion

//#region Load AccountHead based on ServiceType and ShipmentMode
function loadAccountHeads($serviceTypeSelect, selectedHead = null) {
    let serviceTypeId = $serviceTypeSelect ? $serviceTypeSelect.val() : $('#ServiceType').val();
    let shipmentModeId = $('#ShipmentModeID').val();
    let $accountHeadSelect = $('#AccountHead');

    // Clear dropdown
    if (!shipmentModeId) {
        $accountHeadSelect.empty().append('<option value="">Select Shipment Mode</option>');
        if (window.reinitCustomDropdownById) window.reinitCustomDropdownById('AccountHead');
        return;
    }

    if (!serviceTypeId) {
        $accountHeadSelect.empty().append('<option value="">Select Accounts Head</option>');
        if (window.reinitCustomDropdownById) window.reinitCustomDropdownById('AccountHead');
        return;
    }

    $accountHeadSelect.empty().append('<option value="">Select Accounts Head</option>');

    $.get('/OperationFund/GetAccountsHeadDD', { serviceTypeId: serviceTypeId, shipmentModeId: shipmentModeId }, function (res) {
        res.forEach(item => {
            $accountHeadSelect.append(
                `<option value="${item.value}">${item.text}</option>`
            );
        });

        if (selectedHead) {
            $accountHeadSelect.val(selectedHead);
        }

        if (window.reinitCustomDropdownById) window.reinitCustomDropdownById('AccountHead');
    });
}

$(document).on('change', '#ServiceType', function () {
    loadAccountHeads($(this));
});
//#endregion

//#region Load Job Entry List
let jobTable = null;
let editingOfrNo = '';
window.gctlRenderers = window.gctlRenderers || {};

function formatDate(date) {
    if (!date) return '';
    let d = new Date(date);
    if (isNaN(d.getTime())) return date;
    let day = String(d.getDate()).padStart(2, '0');
    let month = String(d.getMonth() + 1).padStart(2, '0');
    let year = d.getFullYear();
    return `${day}/${month}/${year}`;
}

window.gctlRenderers.formatDate = function (data) { return formatDate(data); };
window.gctlRenderers.renderAddress = function (data) {
    const raw = data != null ? String(data) : '';
    const escaped = raw
        .replace(/&/g, '&amp;')
        .replace(/</g, '&lt;')
        .replace(/>/g, '&gt;')
        .replace(/"/g, '&quot;')
        .replace(/'/g, '&#39;');
    return `<span class="ofr-addr-cell" title="${escaped}">${escaped}</span>`;
};

function loadJobEntryList() {
    jobTable = $.gctlGrid.initFromModel({
        gridId: 'JobTable',
        ajaxData: function (d) {
            d.customerid = getFilterVal('#Customer');
            d.shipmentmodeid = getFilterVal('#Job-ShipmentMode');
            d.dateFrom = $('#dateFrom').val();
            d.dateTo = $('#dateTo').val();
            d.branch = getFilterVal('#fBranch');
            d.port = getFilterVal('#fPort');
            d.jobStatus = getFilterVal('#fJobStatus');
            d.editOfrNo = editingOfrNo;
        }
    });

    if (jobTable && typeof jobTable.on === 'function') {
        jobTable.on('draw.dt', function () {
            if (editingOfrNo) {
                const $radios = $('#JobTable tbody input[name="jobSelect"]');
                $radios.prop('checked', true).data('waschecked', true).closest('tr').addClass('selected-row');
            }
        });
    }
}
//#endregion

//#region Generate Requisition No function
function generateRequisitionNo(jobNo) {
    return $.ajax({
        url: "/OperationFund/GenerateRequisitionNo",
        type: "GET",
        data: { jobNo: jobNo }
    });
}
//#endregion

function setMetaField(selector, value) {
    const text = (value !== null && value !== undefined && String(value).trim() !== '') ? String(value).trim() : '';
    $(selector).text(text || '-').attr('title', text);
}

function setJobMetaFields(data) {
    const jobNo = data.jobNo || '';
    $('#Job-JoBNO').val(jobNo);
    setMetaField('#Job-JoBNO-Text', jobNo);
    setMetaField('#Job-ShipmentModeInput', data.shipmentMode);
    setMetaField('#Job-CustomerName', data.customerName);
    setMetaField('#Job-LCValue', data.lcValue);
    setMetaField('#Job-InvoiceNo', data.invoiceNo);
    setMetaField('#Job-HAWB', data.hawb);
    setMetaField('#Job-MatDescription', data.materialDescription);
    setMetaField('#Job-Qty', data.qty);
    setMetaField('#Job-Weight', data.weight);

    if (data.currencyID) {
        setCurrencyValue('#Job-Currencies', data.currencyID, true);
    } else {
        setCurrencyValue('#Job-Currencies', '', true);
    }

    const invVal = (data.invoiceValue !== null && data.invoiceValue !== undefined && String(data.invoiceValue).trim() !== '')
        ? String(data.invoiceValue).trim()
        : '';
    const currText = data.currencyID ? ($('#Job-Currencies option:selected').text() || '').trim() : '';
    const invDisplay = (invVal && currText && currText !== 'Select C..') ? `${invVal} ${currText}` : invVal;
    setMetaField('#Job-InvoiceValue', invDisplay);
}

function clearJobMetaFields() {
    $('#Job-JoBNO').val('');
    $('#Job-JoBNO-Text, #Job-ShipmentModeInput, #Job-CustomerName, #Job-LCValue, #Job-InvoiceNo, #Job-InvoiceValue, #Job-HAWB, #Job-MatDescription, #Job-Qty, #Job-Weight')
        .text('-')
        .attr('title', '');
    setCurrencyValue('#Job-Currencies', '', true);
}

//#region Get Requisition Header Info
$(document).on('click', 'input[name="jobSelect"]', function (e) {
    if (editingOfrNo) {
        e.preventDefault();
        $(this).prop('checked', true).data('waschecked', true);
        return false;
    }

    if ($(this).prop('checked') && $(this).data('waschecked')) {
        $(this).prop('checked', false);
        $(this).data('waschecked', false);

        clearJobHeaderFields();
    } else {
        $('input[name="jobSelect"]').data('waschecked', false);
        $(this).data('waschecked', true);

        let jobno = $(this).val();

        $.ajax({
            url: "/OperationFund/GetHeaderData",
            type: "GET",
            data: { jobno: jobno },
            success: function (headerdata) {
                if (!headerdata) {
                    toastr.warning("No job data found!");
                    clearJobHeaderFields();
                    return;
                }

                setJobMetaFields(headerdata);
                $("#ShipmentModeID").val(headerdata.shipmentModeID);     // ID
                $("#CustomerID").val(headerdata.customerID);     // ID

                generateRequisitionNo(jobno).done(function (res) {
                    if (res && res.requisitionNo) {
                        $("#Job-RequisitionNo").val(res.requisitionNo);
                    } else {
                        $("#Job-RequisitionNo").val('');
                        toastr.warning("Failed to generate Requisition No");
                    }
                }).fail(function () {
                    $("#Job-RequisitionNo").val('');
                    toastr.error("Error generating Requisition No");
                });
                ClearTmpDetail();
                loadAccountHeads($('#ServiceType'));
            },
            error: function () {
                console.error("Error loading header data", xhr);
                clearJobHeaderFields();
            }
        });
    }
});
//#endregion

//#region Clear Job Header Fileds
function clearJobHeaderFields() {
    clearJobMetaFields();
    $("#Job-RequisitionNo,#ShipmentModeID,#CustomerID").val("");
    // window.setSelect('#Job-Currencies', '', true);
    loadAccountHeads($('#ServiceType'));
}
//#endregion

function applyQuickRange(range) {
    const today = new Date();
    let fromDate = null;
    let toDate = new Date();

    switch (range) {
        case 'today':
            fromDate = new Date();
            break;
        case '7d':
        case 'last7':
            fromDate = new Date();
            fromDate.setDate(today.getDate() - 7);
            break;
        case '30d':
        case 'last30':
            fromDate = new Date();
            fromDate.setDate(today.getDate() - 30);
            break;
        case '3m':
        case 'last90':
            fromDate = new Date();
            fromDate.setMonth(today.getMonth() - 3);
            break;
        case 'this_month':
        case 'thisMonth':
            fromDate = new Date(today.getFullYear(), today.getMonth(), 1);
            break;
        case 'this_year':
        case 'thisYear':
            fromDate = new Date(today.getFullYear(), 0, 1);
            break;
        default:
            fromDate = new Date();
            fromDate.setMonth(today.getMonth() - 3);
            break;
    }

    const formatDateVal = (d) => {
        const dd = String(d.getDate()).padStart(2, '0');
        const mm = String(d.getMonth() + 1).padStart(2, '0');
        const yyyy = d.getFullYear();
        return `${dd}/${mm}/${yyyy}`;
    };

    if (fromDate) {
        let fStr = formatDateVal(fromDate);
        if (typeof window.setDate === 'function') {
            window.setDate('#dateFrom', fStr);
        } else {
            $('#dateFrom').val(fStr);
        }
    }
    if (toDate) {
        let tStr = formatDateVal(toDate);
        if (typeof window.setDate === 'function') {
            window.setDate('#dateTo', tStr);
        } else {
            $('#dateTo').val(tStr);
        }
    }
}

function getFilterVal(selector) {
    const $el = $(selector);
    if (!$el.length) return '';
    const inst = $el.data('customDdInstance');
    if (inst) {
        if (Array.isArray(inst.selected)) {
            return inst.selected.filter(function (v) { return !!v; }).join(',');
        }
        if (inst.selected !== undefined && inst.selected !== null) {
            return String(inst.selected).trim();
        }
    }
    const val = $el.val();
    if (Array.isArray(val)) {
        return val.filter(function (v) { return !!v; }).join(',');
    }
    return (val || '').trim();
}

//#region Ready Part
$(document).ready(function () {
    // Set default Quick Range (Last 3 Months)
    applyQuickRange('3m');

    //Requisition Date
    RequisitionDate();

    //Dropdown
    //InitDropdown('/OperationFund/GetAccountsHeadDD', '#AccountHead', 'Select Accounts Head');
    InitDropdown('/OperationFund/GetServiceTypeDD', '#ServiceType', 'Select Service Type');
    InitDropdown('/OperationFund/GetEmpDD', '#Customer', 'All Customers');
    InitDropdown('/OperationFund/GetShipemtDD', '#Job-ShipmentMode', 'All Modes');
    InitDropdown('/OperationFund/GetBranchDD', '#fBranch', 'All Branches');
    InitDropdown('/OperationFund/GetPortDD', '#fPort', 'All Ports');
    InitDropdown('/OperationFund/GetCurenciesDD', '#Job-Currencies', 'Select C..', function () {
        let inst = $('#Job-Currencies').data('customDdInstance');
        if (inst) inst.setDisabled(true);
    });

    // Quick Range Change Handler
    $('#quickRange').on('change', function () {
        const val = $(this).val();
        if (val) {
            applyQuickRange(val);
            if (jobTable) jobTable.ajax.reload();
        }
    });

    $('#Customer, #Job-ShipmentMode, #fBranch, #fPort, #fJobStatus').on('change', function () {
        if (jobTable) jobTable.ajax.reload();
    });

    $('#dateFrom, #dateTo').on('change keyup', function () {
        if (jobTable) jobTable.ajax.reload();
    });

    //Load list
    loadJobEntryList();

    // Initial state for AccountHead
    loadAccountHeads();
});
//#endregion

function setCurrencyValue(selector, value, disabled) {
    let $el = $(selector);
    let instance = $el.data('customDdInstance');

    if (!instance) {
        // widget not initialized yet — just set the raw select
        $el.val(value || '');
        return;
    }

    let found = instance.data.find(function (d) { return d.id === String(value); });

    instance.selected = value ? [String(value)] : [];
    instance.$input.val(found ? found.text : (value || ''));
    instance._syncOriginalSelect();     // writes back to the real <select>
    instance.setDisabled(!!disabled);   // locks it as readonly
}