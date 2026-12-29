//#region Ready Part
$(document).ready(function () {
    // Set default Quick Range (Last 3 Months)
    applyQuickRange('3m');

    // Load Dropdown
    InitDropdown('/OperationFund/GetEmpDD', '#Bill-Customer', 'All Customers');
    InitDropdown('/OperationFund/GetShipemtDD', '#Bill-ShipmentMode', 'All Modes');
    InitDropdown('/Cascading/GetCompanieBranchSelections', '#fBranch', 'All Branches', null, 'POST');
    InitDropdown('/Cascading/GetPortName', '#fPort', 'All Ports');

    // Initialize Flatpickr if present
    if (typeof flatpickr !== 'undefined') {
        flatpickr("#dateFrom", { dateFormat: "d/m/Y", allowInput: true });
        flatpickr("#dateTo", { dateFormat: "d/m/Y", allowInput: true });
    }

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

    //Load Top and Bottom Grid
    LoadTopGrid();
    LoadBottomGrid();
    ClearTmpDetail();

    //Clear Event Button
    $(document).on("click", "#adjustApprove-Clear", function (e) {
        e.preventDefault();
        ClearForm();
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

    if (fromDate) $('#dateFrom').val(formatDateVal(fromDate));
    if (toDate) $('#dateTo').val(formatDateVal(toDate));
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

//#region Load Top Grid
function LoadTopGrid() {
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
                const $radios = $('#Bill-Table tbody input[name="ApproveChecked"]');
                $radios.prop('checked', true).data('waschecked', true).closest('tr').addClass('selected-row');
            }
        });
    }
}
//#endregion

//#region Load Bottom Grid
function LoadBottomGrid() {
    if (bottomTable) {
        bottomTable.ajax.reload();
        return;
    }
    bottomTable = $.gctlGrid.initFromModel({
        gridId: 'bottomGrid'
    });
}
//#endregion
//#endregion

//#region Dropdown Init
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

            if (Array.isArray(response)) {
                response.forEach(function (item) {
                    let val = item.value !== undefined ? item.value : (item.code !== undefined ? item.code : (item.id !== undefined ? item.id : item));
                    let txt = item.text !== undefined ? item.text : (item.name !== undefined ? item.name : item);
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
    $('#Adjust-ReqNo').val(reqNo);
    setMetaField('#Adjust-ReqNo-Text', reqNo);
    $('#Adjust-JobNo').val(jobNo);
    setMetaField('#Adjust-JobNo-Text', jobNo);
    setMetaField('#Adjust-ReqDate', formatDate(data.ofrDate));
    setMetaField('#Adjust-Shipment', data.shipmentMode);
    setMetaField('#Adjust-Cutomer', data.customerName);
    setMetaField('#Adjust-LCValue', data.lcValue);
    setMetaField('#Adjust-invoiceNo', data.invoiceNo);
    setMetaField('#Adjust-MatDescription', data.materialDescription);
    setMetaField('#Adjust-Qty', data.quantity);
    setMetaField('#Adjust-Weight', data.weight);
}

function clearMetaFields() {
    $('#Adjust-ReqNo, #Adjust-JobNo').val('');
    $('#Adjust-ReqNo-Text, #Adjust-JobNo-Text, #Adjust-Cutomer, #Adjust-invoiceNo, #Adjust-Qty, #Adjust-ReqDate, #Adjust-Shipment, #Adjust-LCValue, #Adjust-MatDescription, #Adjust-Weight')
        .text('-')
        .attr('title', '');
}

//#region Get Requisition Info in Input field and Copied Details Data To Tmp Table
$(document).on('click', 'input[name="ApproveChecked"]', function (e) {
    if (editingOfrNo) {
        e.preventDefault();
        $(this).prop('checked', true).data('waschecked', true);
        return false;
    }

    if ($(this).prop('checked') && $(this).data('waschecked')) {
        // Radio was already checked -> now unchecked
        $(this).prop('checked', false);
        $(this).data('waschecked', false);

        // Clear input fields
        ClearForm();
    } else {
        // Normal check
        $('input[name="ApproveChecked"]').data('waschecked', false);
        $(this).data('waschecked', true);

        // Load header data
        let jobno = $(this).val();

        $.ajax({
            url: "/OFRAdjustApproval/JobDetails",
            type: "GET",
            data: { jobno: jobno },
            success: function (headerdata) {
                console.log(headerdata);
                if (!headerdata || !headerdata.masterData) {
                    toastr.warning("No job data found!");
                    ClearForm();
                    return;
                }
                setMetaFields(headerdata.masterData);

                LoadTmpGrid(jobno);
            },
            error: function (xhr) {
                console.error("Error loading header data", xhr);
                ClearForm();
            }
        });
    }
});
//#endregion

//#region Clear Function Section

//#region Clear Tmp Details Table with filtering Current User
function ClearTmpDetail() {
    $.ajax({
        url: '/OperationFund/ClearTmpDetails/',
        type: 'DELETE',
        success: function (res) {
            console.log("Current User Related Tmp Data Deleted");
            $('#Adjust-Body').html('');
        },
        error: function (err) {
            console.log("Current User Related Tmp Data Deleted Failed");
        }
    });
}
//#endregion

//#region Clear Function
function ClearForm() {
    editingOfrNo = '';
    $('input[name="ApproveChecked"]').prop('checked', false).data('waschecked', false);
    clearMetaFields();
    $("#dateFrom, #dateTo").val("");
    ClearTmpDetail();
    if (jobTable) jobTable.ajax.reload();
    if (bottomTable) bottomTable.ajax.reload();
}
//#endregion

//#endregion

//#region Date Format
function formatDate(date) {
    if (!date) return '';
    let d = new Date(date);
    return d.toLocaleDateString('en-GB');
}
//#endregion

//#region Tmp Grid Section

function fmtAmt(val) {
    const num = parseFloat(val);
    return (!isNaN(num) && Math.abs(num) >= 0.005) ? num.toFixed(2) : '';
}

//#region Load Tmp Details Table with live totals
function LoadTmpGrid(jobNo) {
    $.get('/OFRAdjustApproval/LoadTmpTable', { jobNo: jobNo }, function (res) {
        const $tbody = $('#Adjust-Body');
        $tbody.html('');

        if (!res || res.length === 0) return;
        console.log("Tmp Grid Data:", res);

        let groupedData = {};

        // Group data by serviceType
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
                const adjustAmount =
                    item.adjustAmount && parseFloat(item.adjustAmount) > 0
                        ? parseFloat(item.adjustAmount)
                        : approvalAmount;

                subTotalReq += reqAmount;
                subTotalApproval += approvalAmount;

                const isRecVal = String(item.isReceivetable || '').trim().toUpperCase();
                const isRecText = (isRecVal === 'Y' || isRecVal === 'YES' || isRecVal === '1' || isRecVal === 'TRUE') ? 'Yes' : 'No';

                // Create row
                const $row = $(`
                    <tr>
                        <td class="text-center">${idx + 1}</td>
                        <td>${item.accountHeadName ?? ''}</td>
                        <td class="text-center">${isRecText}</td>

                        <td>
                            <input type="number" class="form-control form-control-sm text-end tmp-amount bg-light"
                                   value="${fmtAmt(reqAmount)}" data-tc="${item.ofrDetailsID}" data-service-type="${serviceType}" readonly />
                        </td>

                        <td>
                            <input type="number" class="form-control form-control-sm text-end bg-light approval-amount"
                                   value="${fmtAmt(approvalAmount)}" data-tc="${item.ofrDetailsID}" data-service-type="${serviceType}" disabled />
                        </td>

                        <td>
                            <input type="number" class="form-control form-control-sm text-end adjust-amount"
                                   value="${fmtAmt(adjustAmount)}" data-tc="${item.ofrDetailsID}" data-service-type="${serviceType}" disabled />
                        </td>

                        <td>
                            <input type="number" class="form-control form-control-sm text-end confirm-amount"
                                   value="${fmtAmt(adjustAmount)}" data-service-type="${serviceType}" data-tc="${item.ofrDetailsID}" />
                        </td>

                        <td>
                            <input type="number" class="form-control form-control-sm text-end diff-amount bg-light"
                                   value="" data-service-type="${serviceType}" readonly />
                        </td>

                        <td>
                            <select class="form-select form-select-sm cashbank-select" data-tc="${item.ofrDetailsID}">
                                <option value="" selected>Cash/Bank</option>
                                <option value="Cash">Cash</option>
                                <option value="Bank">Bank</option>
                                <option value="Employee">Employee</option>
                            </select>
                        </td>

                        <td>
                            <select class="form-select form-select-sm bankaccount-select" data-tc="${item.ofrDetailsID}" disabled>
                                <option value=""></option>
                            </select>
                        </td>
                    </tr>
                `);

                // Append row
                $tbody.append($row);

                // Cash/Bank value set (handles "Bank", "10200400003", "Cash", "10200400001", "Employee", "10100100001", "10200300004"; empty => 'Cash/Bank')
                let cbVal = (item.cashBank || '').trim();
                if (cbVal === '10200400003') cbVal = 'Bank';
                else if (cbVal === '10200400001') cbVal = 'Cash';
                else if (cbVal === '10100100001' || cbVal === '10200300004') cbVal = 'Employee';
                else if (cbVal !== 'Cash' && cbVal !== 'Bank' && cbVal !== 'Employee') cbVal = '';
                $row.find('.cashbank-select').val(cbVal);

                // Load bank accounts and auto-select Bank
                loadBankAccounts($row.find('.cashbank-select'), item.bankAccount);
            });

            // Subtotal row
            $tbody.append(`
                <tr class="subtotal-row" data-service-type="${serviceType}">
                    <td colspan="3" class="text-end fw-bold fs-8">Subtotal</td>
                    <td class="subtotal-req text-end fw-bold fs-8">${fmtAmt(subTotalReq)}</td>
                    <td class="subtotal-approval text-end fw-bold fs-8">${fmtAmt(subTotalApproval)}</td>
                    <td class="subtotal-adjust text-end fw-bold fs-8"></td>
                    <td class="subtotal-confirm text-end fw-bold fs-8"></td>
                    <td class="subtotal-diff text-end fw-bold fs-8"></td>
                    <td colspan="2"></td>
                </tr>
            `);
        });

        // Grand Total
        const grandTotalReq = res.reduce((sum, item) => sum + (parseFloat(item.amount) || 0), 0);
        const grandTotalApproval = grandTotalReq;

        $tbody.append(`
            <tr class="grand-total-row">
                <td colspan="3" class="text-end fs-8 fw-bold">Grand Total</td>
                <td class="grand-total-req text-end fw-bold fs-8">${fmtAmt(grandTotalReq)}</td>
                <td class="grand-total-approval text-end fw-bold fs-8">${fmtAmt(grandTotalApproval)}</td>
                <td class="grand-total-adjust text-end fw-bold fs-8">—</td>
                <td class="grand-total-confirm text-end fw-bold fs-8"></td>
                <td class="grand-total-diff text-end fw-bold fs-8"></td>
                <td colspan="2"></td>
            </tr>
        `);

        // Recalculate totals for Adjust / Confirm / Diff
        recalcAdjustAndDiffTotals();
    });
}
//#endregion

//#region Calculate SubTotal and Grand Total
function recalcAdjustAndDiffTotals() {
    let adjustTotalsByService = {};
    let confirmTotalsByService = {};
    let diffTotalsByService = {};

    let grandAdjust = 0;
    let grandConfirm = 0;
    let grandDiff = 0;

    $('#Adjust-Body tr').each(function () {
        const $tr = $(this);
        if ($tr.hasClass('subtotal-row') || $tr.hasClass('grand-total-row')) return;

        const serviceType = $tr.find('.confirm-amount').data('service-type');

        const adjustAmt = parseFloat($tr.find('.adjust-amount').val()) || 0;
        const confirmAmt = parseFloat($tr.find('.confirm-amount').val()) || 0;
        const diffAmt = adjustAmt - confirmAmt;

        // Show difference in row
        $tr.find('.diff-amount').val(fmtAmt(diffAmt));

        // Initialize service bucket if needed
        if (!adjustTotalsByService[serviceType]) {
            adjustTotalsByService[serviceType] = 0;
            confirmTotalsByService[serviceType] = 0;
            diffTotalsByService[serviceType] = 0;
        }

        // Accumulate totals
        adjustTotalsByService[serviceType] += adjustAmt;
        confirmTotalsByService[serviceType] += confirmAmt;
        diffTotalsByService[serviceType] += diffAmt;

        grandAdjust += adjustAmt;
        grandConfirm += confirmAmt;
        grandDiff += diffAmt;
    });

    // Update subtotal rows
    $('#Adjust-Body tr.subtotal-row').each(function () {
        const serviceType = $(this).data('service-type');

        $(this).find('.subtotal-adjust')
            .text(fmtAmt(adjustTotalsByService[serviceType] || 0));

        $(this).find('.subtotal-confirm')
            .text(fmtAmt(confirmTotalsByService[serviceType] || 0));

        $(this).find('.subtotal-diff')
            .text(fmtAmt(diffTotalsByService[serviceType] || 0));
    });

    // Update grand total row
    $('.grand-total-adjust').text(fmtAmt(grandAdjust));
    $('.grand-total-confirm').text(fmtAmt(grandConfirm));
    $('.grand-total-diff').text(fmtAmt(grandDiff));
}

// Live update
$(document).on('input', '.confirm-amount', function () {
    recalcAdjustAndDiffTotals();
});
//#endregion

//#region Load Bank Accounts Dropdown
const bankAccountCache = {};
const bankAccountRequests = {};

function renderBankAccountOptions($bankSelect, value, res, selectedBank) {
    $bankSelect.empty().append('<option value="">Select Account</option>');
    if (res && res.length > 0) {
        res.forEach(item => {
            $bankSelect.append(`<option value="${item.value}">${item.text}</option>`);
        });
    }

    // Auto-select Bank Account if provided
    if (selectedBank && selectedBank !== 'Cash') {
        $bankSelect.val(selectedBank);
    } else if (value === '10200400001' && res && res.length > 0) {
        $bankSelect.val(res[0].value);
    }
}

function loadBankAccounts($cashBankSelect, selectedBank = null) {
    let value = $cashBankSelect.val();
    let tc = $cashBankSelect.data('tc');
    let $bankSelect = $('.bankaccount-select[data-tc="' + tc + '"]');

    if (!value) {
        $bankSelect.empty().append('<option value=""></option>').val('').prop('disabled', true);
        return;
    }

    if (value === 'Cash') {
        $bankSelect.empty().append('<option value="Cash"></option>').val('Cash').prop('disabled', true);
        return;
    }

    $bankSelect.empty().append('<option value="">Select Account</option>');
    $bankSelect.prop('disabled', false);

    // Load bank accounts via AJAX (include saved account only when pre-loading an existing row)
    let includeAccount = (selectedBank && selectedBank !== 'Cash') ? selectedBank : '';
    if (includeAccount) {
        $.get('/OFRAdjustApproval/BankAccountDD', { value: value, includeAccount: includeAccount }, function (res) {
            renderBankAccountOptions($bankSelect, value, res, selectedBank);
        });
        return;
    }

    if (bankAccountCache[value]) {
        renderBankAccountOptions($bankSelect, value, bankAccountCache[value], selectedBank);
        return;
    }

    if (!bankAccountRequests[value]) {
        bankAccountRequests[value] = $.get('/OFRAdjustApproval/BankAccountDD', { value: value, includeAccount: '' })
            .done(function (res) {
                bankAccountCache[value] = res || [];
            })
            .always(function () {
                delete bankAccountRequests[value];
            });
    }

    bankAccountRequests[value].done(function (res) {
        renderBankAccountOptions($bankSelect, value, res, selectedBank);
    });
}

$(document).on('change', '.cashbank-select', function () {
    loadBankAccounts($(this));
});
//#endregion

//#region Bill Adjust Amount
var OFRBillAdjustDao = {
    saveBillAdjust: function (data) {
        return $.ajax({
            url: '/OFRAdjustApproval/SaveAdjustApproval',
            type: 'POST',
            contentType: 'application/json',
            data: JSON.stringify(data)
        });
    }
};

$('#adjustApprove-SaveBtn').on('click', function () {
    let adjustList = [];
    let isValid = true;
    let validationMsg = "";

    $('#Adjust-Body tr').each(function () {
        let $tr = $(this);

        let $confirmamount = $tr.find('.confirm-amount');
        if ($confirmamount.length === 0) return;

        let ofrDetailsID = $confirmamount.data('tc');
        let confirmVal = $confirmamount.val();
        let confirmamount = parseFloat(confirmVal);

        if (confirmVal === "" || isNaN(confirmamount) || confirmamount < 0) {
            isValid = false;
            validationMsg = "All rows must have a valid confirm amount.";
            $confirmamount.addClass('is-invalid');
            return false;
        } else {
            $confirmamount.removeClass('is-invalid');
        }

        let $cbSelect = $tr.find('.cashbank-select');
        let cashBank = ($cbSelect.val() || '').trim();
        let approvalAmt = parseFloat($tr.find('.approval-amount').val()) || 0;
        let adjustAmt = parseFloat($tr.find('.adjust-amount').val()) || 0;
        let isUnchanged =
            Math.round(confirmamount * 100) === Math.round(adjustAmt * 100) &&
            Math.round(adjustAmt * 100) === Math.round(approvalAmt * 100);

        if (!cashBank && !isUnchanged) {
            isValid = false;
            validationMsg = "Please select Cash/Bank for rows where Confirm/Adjust Amount differs from Approval Amount.";
            $cbSelect.addClass('is-invalid');
            return false;
        } else {
            $cbSelect.removeClass('is-invalid');
        }

        let $bankSelect = $tr.find('.bankaccount-select');
        let bankAccount = $bankSelect.val() || '';

        if (!cashBank) {
            cashBank = '';
            bankAccount = '';
            $bankSelect.removeClass('is-invalid');
        } else if (cashBank === 'Cash') {
            bankAccount = 'Cash';
        } else if (cashBank === 'Bank' || cashBank === 'Employee') {
            if (!bankAccount || bankAccount === 'Cash') {
                isValid = false;
                validationMsg = `Please select an account for all ${cashBank} rows.`;
                $bankSelect.addClass('is-invalid');
                return false;
            } else {
                $bankSelect.removeClass('is-invalid');
            }
        }

        let diffAmount = parseFloat($tr.find('.diff-amount').val()) || 0;

        adjustList.push({
            OFRNo: $('#Adjust-ReqNo').val(),
            OFR_DetailsID: ofrDetailsID,
            ConfirmAmount: confirmamount,
            DifferentAmount: diffAmount,
            CashBank: cashBank,
            BankAcount: bankAccount
        });
    });

    if (!isValid) {
        toastr.warning(validationMsg);
        return;
    }

    console.log(adjustList);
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
            ClearForm();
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
        url: "/OFRAdjustApproval/EditDetails",
        type: "GET",
        data: { ofrNo: ofrNo },
        success: function (res) {
            console.log("Edit click response:", res);

            if (!res.success || !res.masterData) {
                toastr.warning(res.message || "Failed to load details");
                ClearForm();
                return;
            }

            let data = res.masterData;

            // Header fields fill
            setMetaFields(data);

            // Show only this edited row (selected) in the top grid
            editingOfrNo = data.ofrNo || ofrNo;
            if (jobTable) {
                jobTable.ajax.reload(null, true);
            }

            // Load temp details grid
            LoadTmpGrid(data.jobNo);
            toastr.success(res.message);
        },
        error: function (xhr) {
            console.error("Error loading requisition data", xhr);
            ClearForm();
        }
    });
});
//#endregion