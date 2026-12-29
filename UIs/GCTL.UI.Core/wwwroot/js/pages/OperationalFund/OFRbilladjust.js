//#region Ready Part
$(document).ready(function () {
    // Set default Quick Range (Last 3 Months)
    applyQuickRange('3m');

    //Load Dropdown
    InitDropdown('/OperationFund/GetEmpDD', '#Bill-Customer', 'All Customers');
    InitDropdown('/OperationFund/GetShipemtDD', '#Bill-ShipmentMode', 'All Modes');
    InitDropdown('/OperationFund/GetBranchDD', '#fBranch', 'All Branches');
    InitDropdown('/OperationFund/GetPortDD', '#fPort', 'All Ports');

    // Quick Range Change Handler
    $('#quickRange').on('change', function () {
        const val = $(this).val();
        if (val) {
            applyQuickRange(val);
            if (jobTable) jobTable.ajax.reload();
        }
    });

    $('#Bill-Customer, #Bill-ShipmentMode, #fBranch, #fPort, #fJobStatus').on('change', function () {
        if (jobTable) jobTable.ajax.reload();
    });

    $('#dateFrom, #dateTo').on('change keyup', function () {
        if (jobTable) jobTable.ajax.reload();
    });

    //Load Requisition List For Top Grid for Bill Adjust UI
    loadRequisitionList();
    ClearTmpDetail();
    // Set Entry Date
    $('#CreateDate').text(DateTimeBDFormate());
    BottomGrid();

    //Clear Event Button
    $(document).on("click", "#BillAdjust-Clear", function (e) {
        e.preventDefault();
        ClearBillAdjustForm();
    });
});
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

//#region Grid Section
let jobTable = null;
let bottomTable = null;
let editingOfrNo = '';
window.gctlRenderers = window.gctlRenderers || {};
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

function loadRequisitionList() {
    jobTable = $.gctlGrid.initFromModel({
        gridId: 'Bill-Table',
        ajaxData: function (d) {
            d.customerid = getFilterVal('#Bill-Customer');
            d.shipmentmodeid = getFilterVal('#Bill-ShipmentMode');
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
                const $radios = $('#Bill-Table tbody input[name="AdjustSelect"]');
                $radios.prop('checked', true).data('waschecked', true).closest('tr').addClass('selected-row');
            }
        });
    }
}

function BottomGrid() {
    if (bottomTable) {
        bottomTable.ajax.reload();
        return;
    }
    bottomTable = $.gctlGrid.initFromModel({
        gridId: 'bottomGrid'
    });
}
//#endregion

//#region Tmp Grid Section

function fmtAmt(val) {
    const num = parseFloat(val);
    return (!isNaN(num) && Math.abs(num) >= 0.005) ? num.toFixed(2) : '';
}

//#region Load Tmp Details Table with live totals
function TmpDetailsLoad(jobNo) {
    if (!jobNo) jobNo = $('#BillAdjust-JobNo').val();
    $.get('/OFRBillAdjust/TmpDetailsBillAdjustUI', { jobNo: jobNo }, function (res) {
        const $tbody = $('#BillAdjust-Body');
        $tbody.html('');

        if (!res || res.length === 0) return;
        console.log(res);
        let groupedData = {};

        // Group by serviceType
        res.forEach(item => {
            const service = item.serviceTypeName || 'Other';
            if (!groupedData[service]) groupedData[service] = [];
            groupedData[service].push(item);
        });

        Object.keys(groupedData).forEach(serviceType => {
            let subTotalReq = 0;
            let subTotalApproval = 0;

            groupedData[serviceType].forEach((item, idx) => {
                const reqAmount = parseFloat(item.amount) || 0;
                const approvalAmount = parseFloat(item.approvalAmount) || 0;
                //const diffentAmount = parseFloat(item.diffentAmount) || 0;

                //const approvalAmount = reqAmount;
                const adjustAmount =
                    item.adjustAmount && parseFloat(item.adjustAmount) > 0
                        ? parseFloat(item.adjustAmount)
                        : approvalAmount;

                subTotalReq += reqAmount;
                subTotalApproval += approvalAmount;

                const isRecVal = String(item.isReceivetable || '').trim().toUpperCase();
                const isRecText = (isRecVal === 'Y' || isRecVal === 'YES' || isRecVal === '1' || isRecVal === 'TRUE') ? 'Yes' : 'No';

                $tbody.append(`
                    <tr>
                        <td class="text-center">${idx + 1}</td>
                        <td>${item.accountHeadName}</td>
                        <td class="text-center">${isRecText}</td>
                        <td class="text-center">${item.serviceTypeName}</td>
                         <!-- Remarks -->
                        <td>${item.remark ?? ''}</td>
                        <!-- Req. Amount readonly -->
                        <td>
                            <input type="number"
                                   class="form-control form-control-sm text-end tmp-amount bg-light"
                                   value="${fmtAmt(reqAmount)}"
                                   data-tc="${item.ofrDetailsID}"
                                   data-service-type="${serviceType}"
                                   readonly />
                        </td>
                        <!-- Approval Amount readonly -->
                        <td>
                            <input type="number"
                                   class="form-control form-control-sm text-end bg-light approval-amount"
                                   value="${fmtAmt(approvalAmount)}"
                                   data-tc="${item.ofrDetailsID}"
                                   data-service-type="${serviceType}" disabled />
                        </td>
                         <!-- Adjust Amount editable -->
                        <td>
                            <input type="number"
                                   class="form-control form-control-sm text-end adjust-amount"
                                   value="${fmtAmt(adjustAmount)}"
                                   data-tc="${item.ofrDetailsID}"
                                   data-service-type="${serviceType}" />
                        </td>
                         <!-- Differen Amount readonly -->
                        <td>
                            <input type="number"
                                   class="form-control form-control-sm text-end diff-amount bg-light"
                                   value="${fmtAmt(approvalAmount - adjustAmount)}"
                                   data-tc="${item.ofrDetailsID}"
                                   data-service-type="${serviceType}"
                                   readonly />
                        </td>
                    </tr>
                `);
            });

            // Subtotal row
            $tbody.append(`
                <tr class="subtotal-row" data-service-type="${serviceType}">
                    <td colspan="5" class="text-end fw-bold fs-8">Subtotal</td>
                    <td class="subtotal-req text-end fw-bold fs-8">${fmtAmt(subTotalReq)}</td>
                    <td class="subtotal-approval text-end fw-bold fs-8">${fmtAmt(subTotalApproval)}</td>
                    <td class="subtotal-adjust text-end fw-bold fs-8"></td>
                    <td class="subtotal-diff text-end fw-bold fs-8"></td>
                </tr>
            `);

        });

        // Grand Total row
        const grandTotalReq = res.reduce((sum, item) => sum + (parseFloat(item.amount) || 0), 0);
        const grandTotalApproval = grandTotalReq;

        $tbody.append(`
            <tr class="grand-total-row">
                <td colspan="5" class="text-end fs-8 fw-bold">Grand Total</td>
                <td class="grand-total-req text-end fw-bold fs-8">${fmtAmt(grandTotalReq)}</td>
                <td class="grand-total-approval text-end fw-bold fs-8">${fmtAmt(grandTotalApproval)}</td>
                <td class="grand-total-adjust text-end fw-bold fs-8"></td>
                <td class="grand-total-diff text-end fw-bold fs-8"></td>
            </tr>
        `);

        recalcAdjustAndDiffTotals();

    });
}
//#endregion

//#region Calculate SubTotal and Grand Total
function recalcAdjustAndDiffTotals() {

    let adjustTotalsByService = {};
    let diffTotalsByService = {};

    let grandAdjust = 0;
    let grandDiff = 0;

    $('#BillAdjust-Body tr').each(function () {
        const $tr = $(this);
        if ($tr.hasClass('subtotal-row') || $tr.hasClass('grand-total-row')) return;

        const serviceType = $tr.find('.adjust-amount').data('service-type');

        const approveAmt = parseFloat($tr.find('.approval-amount').val()) || 0;
        const adjustAmt = parseFloat($tr.find('.adjust-amount').val()) || 0;

        const diffAmt = approveAmt - adjustAmt;

        // set difference live
        $tr.find('.diff-amount').val(fmtAmt(diffAmt));

        // group totals
        if (!adjustTotalsByService[serviceType]) {
            adjustTotalsByService[serviceType] = 0;
            diffTotalsByService[serviceType] = 0;
        }

        adjustTotalsByService[serviceType] += adjustAmt;
        diffTotalsByService[serviceType] += diffAmt;

        grandAdjust += adjustAmt;
        grandDiff += diffAmt;
    });

    // update subtotal rows
    $('#BillAdjust-Body tr.subtotal-row').each(function () {
        const serviceType = $(this).data('service-type');

        $(this).find('.subtotal-adjust')
            .text(fmtAmt(adjustTotalsByService[serviceType] || 0));

        $(this).find('.subtotal-diff')
            .text(fmtAmt(diffTotalsByService[serviceType] || 0));
    });

    // update grand total
    $('.grand-total-adjust').text(fmtAmt(grandAdjust));
    $('.grand-total-diff').text(fmtAmt(grandDiff));
}

// Live update
$(document).on('input', '.adjust-amount', function () {
    recalcAdjustAndDiffTotals();
});


//#endregion

//#endregion

//#region Dropdown Init Section
function InitDropdown(url, selector, placeholder, callback) {
    $.ajax({
        url: url,
        type: 'GET',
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

function setMetaField(selector, value) {
    const text = (value !== null && value !== undefined && String(value).trim() !== '') ? String(value).trim() : '';
    $(selector).text(text || '-').attr('title', text);
}

function setMetaFields(data) {
    const reqNo = data.ofrNo || '';
    const jobNo = data.jobNo || '';
    $('#BillAdjust-ReqNo').val(reqNo);
    setMetaField('#BillAdjust-ReqNo-Text', reqNo);
    $('#BillAdjust-JobNo').val(jobNo);
    setMetaField('#BillAdjust-JobNo-Text', jobNo);
    setMetaField('#BillAdjust-ReqDate', formatDate(data.ofrDate));
    setMetaField('#BillAdjust-Shipment', data.shipmentMode);
    setMetaField('#BillAdjust-Cutomer', data.customerName);
    setMetaField('#BillAdjust-LCValue', data.lcValue);
    setMetaField('#BillAdjust-invoiceNo', data.invoiceNo);
    setMetaField('#BillAdjust-MatDescription', data.materialDescription);
    setMetaField('#BillAdjust-Qty', data.quantity);
    setMetaField('#BillAdjust-Weight', data.weight);
}

function clearMetaFields() {
    $('#BillAdjust-ReqNo, #BillAdjust-JobNo').val('');
    $('#BillAdjust-ReqNo-Text, #BillAdjust-JobNo-Text, #BillAdjust-Cutomer, #BillAdjust-invoiceNo, #BillAdjust-Qty, #BillAdjust-ReqDate, #BillAdjust-Shipment, #BillAdjust-LCValue, #BillAdjust-MatDescription, #BillAdjust-Weight')
        .text('-')
        .attr('title', '');
}

//#region Clear Function Section

//#region Clear Tmp Details Table with filtering Current User
function ClearTmpDetail() {
    $.ajax({
        url: '/OperationFund/ClearTmpDetails/',
        type: 'DELETE',
        success: function (res) {
            console.log("Current User Related Tmp Data Deleted");
            $('#BillAdjust-Body').empty();

        },
        error: function (err) {
            console.log("Current User Related Tmp Data Deleted Failed");
        }
    });
}
//#endregion

//#region Clear Function
function ClearBillAdjustForm() {
    editingOfrNo = '';
    $('.job-radio').prop('checked', false);
    $('input[name="AdjustSelect"]').prop('checked', false).data('waschecked', false);
    clearMetaFields();
    $("#BillAdjust-Search, #Appro-SearchInput, #BillAdjust-Port, #BillAdjust-DutyChalan, #BillAdjust-Asycoda, #BillAdjust-Shipping").val("");
    ClearTmpDetail();
    if (jobTable) jobTable.ajax.reload();
    if (bottomTable) bottomTable.ajax.reload();
}
//#endregion

//#endregion

//#region Get Requisition Info in Input field and Copied Details Data To Tmp Table
$(document).on('click', 'input[name="AdjustSelect"]', function (e) {
    if (editingOfrNo) {
        e.preventDefault();
        $(this).prop('checked', true).data('waschecked', true);
        return false;
    }

    if ($(this).prop('checked') && $(this).data('waschecked')) {
        // Radio was already checked → now unchecked
        $(this).prop('checked', false);
        $(this).data('waschecked', false);

        // Clear input fields
        ClearBillAdjustForm();

    } else {
        // Normal check
        $('input[name="AdjustSelect"]').data('waschecked', false);
        $(this).data('waschecked', true);

        // Load header data
        let jobno = $(this).val();

        $.ajax({
            url: "/OFRBillAdjust/BillAdjustUIDetails",
            type: "GET",
            data: { jobno: jobno },
            success: function (headerdata) {
                console.log(headerdata);
                if (!headerdata || !headerdata.masterData) {
                    toastr.warning("No job data found!");
                    ClearBillAdjustForm();
                    return;
                }
                setMetaFields(headerdata.masterData);

                TmpDetailsLoad(jobno);

            },
            error: function (xhr) {
                console.error("Error loading header data", xhr);
                ClearBillAdjustForm();
            }
        });
    }
});

//#endregion

//#region Bill Adjust Amount
var OFRBillAdjustDao = {
    saveBillAdjust: function (data) {
        return $.ajax({
            url: '/OFRBillAdjust/SaveApprovalBillAdjust',
            type: 'POST',
            contentType: 'application/json',
            data: JSON.stringify(data)
        });
    }
};
$('#BillAdjust-SaveBtn').on('click', function () {

    let adjustList = [];

    // Get the global charges
    let portCharge = parseFloat($('#BillAdjust-Port').val()) || 0;
    let dutyChalanCharge = parseFloat($('#BillAdjust-DutyChalan').val()) || 0;
    let asycodaCharge = parseFloat($('#BillAdjust-Asycoda').val()) || 0;
    let shipingCharge = parseFloat($('#BillAdjust-Shipping').val()) || 0;

    $('#BillAdjust-Body tr').each(function () {
        let $tr = $(this);

        let $adjustamount = $tr.find('.adjust-amount');
        if ($adjustamount.length === 0) return;

        let ofrDetailsID = $adjustamount.data('tc');
        let adjustAmount = parseFloat($adjustamount.val()) || 0;
        let diffAmount = parseFloat($tr.find('.diff-amount').val()) || 0;

        adjustList.push({
            OFRNo: $('#BillAdjust-ReqNo').val(),
            OFR_DetailsID: ofrDetailsID,
            AdjustAmount: adjustAmount,
            DifferentAmount: diffAmount,
            PortCharge: portCharge,
            DutyChalanCharge: dutyChalanCharge,
            AsycodaCharge: asycodaCharge,
            ShipingCharge: shipingCharge
        });
    });

    if (adjustList.length === 0) {
        toastr.warning("No Bill Adjust data found");
        return;
    }

    const $btn = $(this);
    if ($btn.prop('disabled')) return;
    const origHtml = $btn.html();
    $btn.prop('disabled', true).html('<span class="spinner-border spinner-border-sm me-1"></span>Saving...');

    OFRBillAdjustDao.saveBillAdjust(adjustList)
        .done(function (res) {
            if (res.success) {
                toastr.success(res.message);
            } else {
                toastr.error(res.message);
            }
            ClearBillAdjustForm();
        })
        .fail(function () {
            console.error("Server error while saving Bill Adjust");
        })
        .always(function () {
            $btn.prop('disabled', false).html(origHtml);
        });
});
//#endregion

//#region When User Click Bottom Grid job no Edit Button
$(document).on('click', '.job-no', function () {

    let ofrNo = $(this).data('id') || $(this).text().trim();

    if (!ofrNo) {
        toastr.warning("Invalid OFR No");
        return;
    }

    $.ajax({
        url: "/OFRBillAdjust/EditButtonClicked",
        type: "GET",
        data: { ofrNo: ofrNo },
        success: function (res) {

            console.log("Edit click response:", res);

            if (!res.success) {
                toastr.warning(res.message);
                ClearBillAdjustForm();
                return;
            }

            let data = res.masterData;

            // Header fields fill
            setMetaFields(data);
            $('#BillAdjust-Port').val(data.portCharge)
            $('#BillAdjust-DutyChalan').val(data.dutyChalanCharge)
            $('#BillAdjust-Asycoda').val(data.asycodaCharge)
            $('#BillAdjust-Shipping').val(data.shipingCharge)
            $('#CreateDate').text(formatDatewithTime(data.billAdjustApprovedDate));
            $('#UpdateDate').text(formatDatewithTime(data.billAdjustModifiedDate));


            // Show only this edited row (selected) in the top grid
            editingOfrNo = data.ofrNo || ofrNo;
            if (jobTable) {
                jobTable.ajax.reload(null, true);
            }

            // Load temp details grid
            TmpDetailsLoad(data.jobNo);

            toastr.success(res.message);
        },
        error: function (xhr) {
            console.error("Error loading requisition data", xhr);
            ClearBillAdjustForm();
        }
    });
});

//#endregion

//#region Date Helper Section
//#region Date Formate
function formatDate(date) {
    if (!date) return '';
    let d = new Date(date);
    return d.toLocaleDateString('en-GB');
}
function formatDatewithTime(date) {
    if (!date) return '';

    let d = new Date(date);

    return d.toLocaleString('en-GB', {
        day: '2-digit',
        month: '2-digit',
        year: 'numeric',
        hour: 'numeric',
        minute: '2-digit',
        hour12: true
    })
        .replace(',', '')
        .replace('am', 'AM')
        .replace('pm', 'PM');

}

//#endregion

//#region Function to get current date in Bangladesh time
function DateTimeBDFormate() {
    // BD timezone offset is +6:00 from UTC
    let now = new Date();
    let utc = now.getTime() + (now.getTimezoneOffset() * 60000);
    let bdOffset = 6 * 60 * 60 * 1000;
    let bdTime = new Date(utc + bdOffset);

    // Format DD/MM/YYYY hh:MM AM/PM
    let day = bdTime.getDate().toString().padStart(2, '0');
    let month = (bdTime.getMonth() + 1).toString().padStart(2, '0');
    let year = bdTime.getFullYear();

    let hours = bdTime.getHours();
    let minutes = bdTime.getMinutes().toString().padStart(2, '0');

    let ampm = hours >= 12 ? 'PM' : 'AM';
    hours = hours % 12;
    hours = hours ? hours : 12; // 0 => 12

    return `${day}/${month}/${year} ${hours}:${minutes} ${ampm}`;
}

//#endregion
//#endregion