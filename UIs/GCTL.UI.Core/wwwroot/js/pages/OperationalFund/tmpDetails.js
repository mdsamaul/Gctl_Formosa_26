//#region Validation Function for Tmp Details
function validateTmpDetails(model) {
    if (!$("#Job-RequisitionNo").val()) {
        toastr.warning("Please Enter Requisition No.");
        return false;
    }

    if (!$("#RequisitionDate").val()) {
        toastr.warning("Please Enter Requisition Date.");
        return false;
    }

    if (!$("#ServiceType").val()) {
        toastr.warning("Please Select Service Type.");
        return false;
    }

    //if (!$("#CustomerID").val()) {
    //    toastr.warning("Please Enter Customer Name.");
    //    return false;
    //}

    if (!$("#ShipmentModeID").val()) {
        toastr.warning("Please Enter Shipment Mode.");
        return false;
    }

    const amt = parseFloat(model.Amount);
    if (model.Amount === "" || model.Amount === null || isNaN(amt) || amt <= 0) {
        toastr.warning("Amount must be greater than zero.");
        $("#Amount").addClass("is-invalid").focus();
        return false;
    }
    $("#Amount").removeClass("is-invalid");

    return true;
}
//#endregion

//#region Validation Function for Master 
function MasterValidation(masterdata) {
    if (!$("#Job-RequisitionNo").val()) {
        toastr.warning("Please Enter Requisition No.");
        return false;
    }

    if (!$("#RequisitionDate").val()) {
        toastr.warning("Please Enter Requisition Date.");
        return false;
    }

    //if (!$("#ServiceType").val()) {
    //    toastr.warning("Please Select Service Type.");
    //    return false;
    //}


    if (!$("#ShipmentModeID").val()) {
        toastr.warning("Please Enter Shipment Mode.");
        return false;
    }

    return true;
}
//#endregion

//#region Save TMp Details
function saveTmpDetails() {
    const reqDateVal = $('#RequisitionDate').val();

    const model = {
        Tc: null,
        CustomerNameID: $("#CustomerID").val(),
        ShipmentModeID: $("#ShipmentModeID").val(),
        ReqNo: $("#Job-RequisitionNo").val(),
        RequDate: reqDateVal ? new Date(reqDateVal.split('-').reverse().join('-')).toISOString() : null,
        ServiceTypeID: $("#ServiceType").val(),
        AccountHeadID: $("#AccountHead").val(),
        Amount: $("#Amount").val(),
        Remark: $("#Remark").val(),
        EmployeeID: null,
        JobNo: $("#Job-JoBNO").val()
    };

    if (!validateTmpDetails(model)) {
        $("#TmpSaveBtn").prop("disabled", false);
        return;
    }

    $.ajax({
        url: "/OperationFund/CreateTmpDetails",
        type: "POST",
        contentType: "application/json; charset=utf-8",
        data: JSON.stringify(model),
        success: function (res) {

            if (res.success) {
                //toastr.success(res.message || "Data Saved Successfully");
                clearTmpForm();
                loadTmpDetails();
            } else {
                if (res.message)
                    toastr.warning(res.message);
                else
                    toastr.error(res.message || "Operation Failed");
            }

            // toastr.success(res.message || "Data Saved Successfully");
            // clearTmpForm();
            // loadTmpDetails();
        },
        error: function (err) {
            toastr.error(err.responseJSON?.message || "Insertion Failed");
        },
        complete: function () {
            $("#TmpSaveBtn").prop("disabled", false);
        }
    });
}

//#endregion

//#region Clear Function
function ClearAfterClikButton() {
    if (typeof editingOfrNo !== 'undefined') editingOfrNo = '';
    //uncheck radion button
    $('.job-radio').prop('checked', false);
    $('input[name="jobSelect"]').prop('checked', false).data('waschecked', false);
    if (typeof clearJobMetaFields === 'function') clearJobMetaFields();
    $("#Job-RequisitionNo,#Amount,#Remark,#ShipmentModeID,#CustomerID").val("");
    $("#Job-SearchInput,#Req-Search").val("");
    // Choices dropdowns reset
    const customSelectors = ['ServiceType', 'AccountHead', 'Customer', 'Job-ShipmentMode', 'Job-Currencies'];
    customSelectors.forEach(id => {
        if (window.clearCustomDropdownById) window.clearCustomDropdownById(id);
    });

    $('#Req-selectAll').prop('checked', false);

    //Uncheck all row checkboxes
    $('input[name="ReqSelect"]').prop('checked', false);
    LoadRequisitionList();
    loadJobEntryList();
    if (typeof loadAccountHeads === 'function') {
        loadAccountHeads();
    }
}
function ClearFullForm() {
    if (typeof editingOfrNo !== 'undefined') editingOfrNo = '';
    $('.job-radio').prop('checked', false);
    $('input[name="jobSelect"]').prop('checked', false).data('waschecked', false);
    if (typeof clearJobMetaFields === 'function') clearJobMetaFields();
    $("#Job-RequisitionNo,#Amount,#Remark,#ShipmentModeID,#CustomerID").val("");
    // Choices dropdowns reset
    const customSelectors = ['ServiceType', 'AccountHead', 'Customer', 'Job-ShipmentMode'];
    customSelectors.forEach(id => {
        if (window.clearCustomDropdownById) window.clearCustomDropdownById(id);
    });
    if (typeof loadAccountHeads === 'function') {
        loadAccountHeads();
    }
}
function clearTmpForm() {
    $("#Amount,#Remark").val("");

    // Choices dropdowns reset
    const customSelectors = ['ServiceType', 'AccountHead'];
    customSelectors.forEach(sel => {
        if (window.clearCustomDropdownById) window.clearCustomDropdownById(sel);
    });
}

//#endregion

//#region Delete Tmp Details Data with CurrentUser ID
function deleteTmpDetail(tc) {
    console.log("Deleting TC:", tc);

    $.ajax({
        url: '/OperationFund/DeleteTmpDetail/' + tc,
        type: 'DELETE',
        success: function (res) {
            toastr.success(res.message || "Deleted successfully");
            loadTmpDetails();
        },
        error: function (err) {
            toastr.error(err.responseJSON?.message || "Delete Failed");
        }
    });
}
//#endregion

//#region Clear Tmp Details Table with filtering Current User
function ClearTmpDetail() {
    $.ajax({
        url: '/OperationFund/ClearTmpDetails/',
        type: 'DELETE',
        success: function (res) {
            console.log("Current User Related Tmp Data Deleted");
            loadTmpDetails();
        },
        error: function (err) {
            console.log("Current User Related Tmp Data Deleted Failed");
        }
    });
}
//#endregion

//#region Save Master & Details
function MasterAndDetailSaved() {
    const reqDate = $('#RequisitionDate').val();

    const masterdata = {
        JobNo: $("#Job-JoBNO").val(),
        OFFRDate: reqDate ? new Date(reqDate.split('-').reverse().join('-')).toISOString() : null,
        ExpenseTypeID: $("#ShipmentModeID").val(),
        ServiceTypeID: $("#ServiceType").val(),
        Details: []
    };
    // Collect all tmp amounts from input fields and block blank / <= 0
    let hasInvalidAmount = false;
    $('.tmp-amount').each(function () {
        const $input = $(this);
        const raw = $input.val();
        const amount = parseFloat(raw);
        if (raw === "" || isNaN(amount) || amount <= 0) {
            $input.addClass('is-invalid');
            hasInvalidAmount = true;
        } else {
            $input.removeClass('is-invalid');
        }
        const tc = $input.data('tc'); // row id
        const remark = $(`.tmp-remark[data-tc="${tc}"]`).val() ?? '';

        masterdata.Details.push({
            Tc: tc,
            Amount: amount,
            Remark: remark
        });
    });

    if (hasInvalidAmount) {
        toastr.warning("All rows must have an amount greater than zero.");
        return;
    }
    console.log("Master Data,", masterdata);
    if (!MasterValidation(masterdata)) return;

    $.ajax({
        url: "/OperationFund/CreateMasterDetails",
        type: "POST",
        contentType: "application/json; charset=utf-8",
        data: JSON.stringify(masterdata),
        success: function (res) {
            toastr.success(res.message || "Data Saved Successfully");
            ClearFullForm();
            LoadRequisitionList();
            loadJobEntryList();
            loadTmpDetails();
        },
        error: function (err) {
            toastr.error(err.responseJSON?.message || "Insertion Failed");
        }
    });
}
//#endregion

//#region Ready part
$(document).ready(function () {
    //Clear tmp table
    ClearTmpDetail();
    //Load Tmp Table
    loadTmpDetails();
    //Click Tmp Save Button
    //$(document).on("click", "#TmpSaveBtn", function (e) {
    //    e.preventDefault();
    //    saveTmpDetails();
    //});
    $(document).on("click", "#TmpSaveBtn", function (e) {
        const $btn = $(this);

        if ($btn.prop("disabled")) {
            return;
        }

        $btn.prop("disabled", true);
        saveTmpDetails();
    });
    //Click Master & Details Save Button
    $(document).on("click", "#Req-SaveBtn", function (e) {
        e.preventDefault();
        MasterAndDetailSaved();
    });

    //Click Master & Details Clear Button
    $(document).on("click", "#Req-Clear", function (e) {
        e.preventDefault();
        ClearAfterClikButton();
        ClearTmpDetail();
    });
});
//#endregion


//#region Load Tmp Details Table with live totals
function fmtAmt(val) {
    const num = parseFloat(val);
    return (!isNaN(num) && Math.abs(num) >= 0.005) ? num.toFixed(2) : '';
}

function loadTmpDetails() {
    $.get('/OperationFund/GetAllTmpVoucherDetails', function (res) {
        const $tbody = $('#expenseTable tbody, #expenseTableBody');
        $tbody.html('');

        if (!res || res.length === 0) return;

        let groupedData = {};

        // Group by serviceType
        res.forEach(item => {
            const service = item.serviceTypeName || 'Other';
            if (!groupedData[service]) groupedData[service] = [];
            groupedData[service].push(item);
        });

        // Render grouped rows + subtotal rows
        Object.keys(groupedData).forEach(serviceType => {
            let subTotal = 0;

            groupedData[serviceType].forEach((item, idx) => {
                const amount = parseFloat(item.amount) || 0;
                subTotal += amount;

                const isRecVal = String(item.isReceivetable || '').trim().toUpperCase();
                const isRecText = (isRecVal === 'Y' || isRecVal === 'YES' || isRecVal === '1' || isRecVal === 'TRUE') ? 'Yes' : 'No';

                $tbody.append(`
                    <tr>
                        <td class="text-center">${idx + 1}</td>
                        <td class="text-start">${item.accountHeadName}</td>
                        <td class="text-center">${isRecText}</td>
                        <td class="text-center">${item.serviceTypeName}</td>
                        <td class="text-end">
                            <input type="number"
                                   class="form-control form-control-sm text-end tmp-amount"
                                   value="${fmtAmt(amount)}"
                                   data-tc="${item.tc}"
                                   data-service-type="${serviceType}" />
                        </td>
                        <td class="text-start">
                            <input type="text"
                                   class="form-control form-control-sm tmp-remark"
                                   value="${item.remark ?? ''}"
                                   data-tc="${item.tc}" />
                        </td>
                        <td class="text-center">
                            <button class="btn btn-sm btn-outline-danger border-0" onclick="deleteTmpDetail(${item.tc})">
                                <i class="bi bi-trash3-fill"></i> Delete
                            </button>
                        </td>
                    </tr>
                `);
            });

            // Subtotal row
            $tbody.append(`
                <tr class="subtotal-row table-light" data-service-type="${serviceType}">
                    <td colspan="4" class="text-end fs-8 fw-bold">
                        Subtotal
                    </td>
                    <td class="subtotal-amount text-end fs-8 fw-bold">${fmtAmt(subTotal)}</td>
                    <td colspan="2"></td>
                </tr>
            `);
        });

        // Grand Total row
        let grandTotal = Object.values(groupedData).reduce((gt, items) => {
            return gt + items.reduce((st, item) => st + (parseFloat(item.amount) || 0), 0);
        }, 0);

        // Grand Total row
        $tbody.append(`
            <tr class="grand-total-row table-secondary">
                <td colspan="4" class="text-end fs-8 fw-bold">Grand Total</td>
                <td class="grand-total-amount text-end fs-8 fw-bold">${fmtAmt(grandTotal)}</td>
                <td colspan="2"></td>
            </tr>
        `);

    });
}

function recalcTotals() {
    let groupedTotals = {};
    let grandTotal = 0;

    // subtotal per service type
    $('#expenseTable tbody tr, #expenseTableBody tr').each(function () {
        const $tr = $(this);
        if ($tr.hasClass('subtotal-row') || $tr.hasClass('grand-total-row')) return;

        const serviceType = $tr.find('input.tmp-amount').data('service-type');
        const amount = parseFloat($tr.find('input.tmp-amount').val()) || 0;

        if (!groupedTotals[serviceType]) groupedTotals[serviceType] = 0;
        groupedTotals[serviceType] += amount;
    });

    // Update subtotal rows & sum grand total
    $('#expenseTable tbody tr.subtotal-row, #expenseTableBody tr.subtotal-row').each(function () {
        const serviceType = $(this).data('service-type');
        const subtotal = groupedTotals[serviceType] || 0;
        $(this).find('.subtotal-amount').text(fmtAmt(subtotal));
        grandTotal += subtotal;
    });

    // Update Grand Total
    $('.grand-total-amount').text(fmtAmt(grandTotal));
}

// Live update
$(document).on('input', '.tmp-amount', recalcTotals);
//#endregion
