(function ($) {
    $.paymentReceiveEntry = function (options) {

        //#region Settings & Options
        var settings = $.extend({
            baseUrl: "/PaymentReceiveEntry",
            formSelector: "#PaymentReceiveEntry-form",
            formContainer: ".js-PaymentReceiveEntry-form-container",
            customerGridId: "CustomerList-grid",
            customerGridSelector: "#CustomerList-grid",
            dueInvoicesGridId: "DueInvoices-grid",
            dueInvoicesGridSelector: "#DueInvoices-grid",
            receivedGridId: "PaymentReceivedHistory-grid",
            receivedGridSelector: "#PaymentReceivedHistory-grid",
            saveSelector: ".js-PaymentReceiveEntry-save",
            clearSelector: ".js-PaymentReceiveEntry-clear",
            deleteSelector: ".js-PaymentReceiveEntry-delete-confirm",
            finalDeleteSelector: ".js-PaymentReceiveEntry-delete, .js-delete, .js-gc-delete-confirm, #deleteModal .btn-danger, .js-confirm-delete, .btn-confirm-delete",
            deleteModal: "#deleteModal",
            printSelector: ".js-PaymentReceiveEntry-print",
            load: function () { }
        }, options);

        var base = (settings.baseUrl || "/PaymentReceiveEntry").replace(/\/+$/, "");
        var saveUrl = base + "/Setup";
        var deleteUrl = base + "/Delete";
        var selectedItemsToDelete = [];
        // How the amount is set against bills:
        //   auto     oldest unpaid bills first (the server decides)   ticked   bills ticked in Due Invoices
        //   typed    bill numbers typed or saved with the payment     advance  no bill, kept for future services
        var due = { mode: 'auto', ticked: {}, count: 0, total: 0, paymentId: '' };
        var editCustomerFilterId = '';

        function getPaymentModelFromForm() {
            var aitVals = $('#AITInvoiceNo').val();
            var aitStr = '';
            if (Array.isArray(aitVals)) {
                aitStr = aitVals.join(', ');
            } else if (aitVals) {
                aitStr = String(aitVals);
            }

            return {
                tc: $('#Tc').val() ? parseFloat($('#Tc').val()) : null,
                paymentReceiveId: $('#PaymentReceiveId').val() || '',
                paymentReceiveDate: $('#PaymentReceiveDate').val() || null,
                customerId: $('#CustomerId').val() || '',
                customerName: $('#CustomerNameDisplay').val() || '',
                billingAddress: $('#BillingAddressHidden').val() || '',
                againstBillList: $('#AgainstBillList').val() || '',
                paymentTypeId: $('#PaymentTypeId').val() || '01',
                paymentModeCode: $('#PaymentModeCode').val() || '001',
                mrNo: $('#MrNo').val() || '',
                mrDate: $('#MrDate').val() || null,
                amount: $('#Amount').val() ? parseFloat($('#Amount').val()) : null,
                bankFeeOnlineCharge: $('#BankFeeOnlineCharge').val() ? parseFloat($('#BankFeeOnlineCharge').val()) : 0,
                ait: $('#AIT').val() ? parseFloat($('#AIT').val()) : 0,
                aitChallanNo: $('#AITChallanNo').val() || '',
                aitInvoiceNo: aitStr,
                remarks: $('#Remarks').val() || '',
                receivedby: $('#Receivedby').val() || '',
                depositedACNo: $('#DepositedACNo').val() || '',
                selectedInvoicesJson: $('#SelectedInvoicesJson').val() || '[]',
                autoAllocate: due.mode === 'auto'
            };
        }

        // Receipt voucher: live preview, JV view and Voucher Report
        var voucher = VoucherView({
            controller: base, grid: settings.receivedGridSelector, labelGrids: [settings.customerGridSelector], preview: '#paymentPreview', printButton: '#paymentPrintSelected', exportPdf: '#paymentExportPdfBtn', exportExcel: '#paymentExportExcelBtn',
            hint: 'Select a customer and enter the amount. The receipt voucher with narration appears here before you save.',
            request: function () { return $('#CustomerId').val() && parseFloat($('#Amount').val()) > 0 ? getPaymentModelFromForm() : null; },
            onPreview: function (r) { if (window.showAllocatedBills) window.showAllocatedBills(r); }
        });
        window.gctlRenderers.customerDue = function (v, type, row) {
            var money = window.gctlRenderers.avMoney(v);
            return row.advance > 0 ? '<span class="two" title="Advance ' + Number(row.advance).toLocaleString('en-US') + '">' + money + '<small>Adv. ' + Number(row.advance).toLocaleString('en-US', { minimumFractionDigits: 2 }) + '</small></span>' : money;
        };
        window.gctlRenderers.paymentCustomer = function (v, type, row) {
            return $('<span>').attr('title', (v || '') + ' (' + row.customerId + ')').text(v || row.customerId)[0].outerHTML;
        };
        //#endregion

        // Prevent DataTables intrusive alert popups
        if ($.fn && $.fn.dataTable) {
            $.fn.dataTable.ext.errMode = 'none';
        }

        $(() => {
            if ($.fn && $.fn.dataTable) {
                $.fn.dataTable.ext.errMode = 'none';
            }

            // Ensure renderers are available globally
            window.gctlRenderers = window.gctlRenderers || {};
            if (!window.gctlRenderers.renderCustomerId) {
                window.gctlRenderers.renderCustomerId = function (data, type, row) {
                    var id = data || (row ? (row.customerId || row.CustomerID || '') : '');
                    return '<a class="custom-grid-link js-select-customer fw-bold text-primary" data-id="' + id + '" style="cursor:pointer; text-decoration:underline;">' + id + '</a>';
                };
            }
            window.gctlRenderers.renderDueInvoiceNo = function (data, type, row) {
                var paid = settledNow(row), no = '<span class="fw-bold text-primary">' + data + '</span>';
                if (!paid) return no;
                return no + (paid >= Number(row.due) ? ' <span class="ofr-chip ok">Full Paid</span>' : ' <span class="ofr-chip wait">Paid ' + formatCurrency(paid) + '</span>');
            };
            window.gctlRenderers.renderDueColumn = function (data, type, row) {
                var paid = settledNow(row);
                return '<span class="ofr-num">' + (paid ? '<del class="text-muted small me-1">' + formatCurrency(data) + '</del>' : '') + formatCurrency(Number(data) - paid) + '</span>';
            };
            if (!window.gctlRenderers.formatCurrency) {
                window.gctlRenderers.formatCurrency = function (data) {
                    return formatCurrency(data);
                };
            }
            window.gctlRenderers.renderBillListPopover = function (data, type, row) {
                var billsStr = data || (row ? (row.billList || row.AgainstBillList || '') : '');
                if (!billsStr || !billsStr.trim()) {
                    return '<span class="text-muted small">-</span>';
                }
                var bills = billsStr.split(/[\r\n,;]+/).map(function (s) { return s.trim(); }).filter(function (s) { return s.length > 0; });
                if (bills.length === 0) {
                    return '<span class="text-muted small">-</span>';
                }
                var rawBills = encodeURIComponent(JSON.stringify(bills));
                return '<div class="bill-list-wrapper d-inline-block">' +
                       '<button type="button" class="btn btn-xs btn-outline-secondary js-toggle-bill-list py-0 px-2" data-bills-json="' + rawBills + '" style="font-size:11px; height:22px; line-height:20px;" title="Click to view ' + bills.length + ' invoices">' +
                       '<i class="fas fa-list-ul text-secondary"></i>' +
                       '</button>' +
                       '</div>';
            };
            window.gctlRenderers.renderBillList = window.gctlRenderers.renderBillListPopover;

            if (!window.gctlRenderers.renderStatusBadge) {
                window.gctlRenderers.renderStatusBadge = function (data) {
                    return '<span class="text-success fw-semibold" style="font-size:12px;">' + (data || 'Approved') + '</span>';
                };
            }
            if (!window.gctlRenderers.renderAITChallan) {
                window.gctlRenderers.renderAITChallan = function (data, type, row) {
                    var fileUrl = data || (row ? (row.aitChallanUpload || row.AITChallanUpload) : '');
                    var challanNo = row ? (row.aitChallanNo || row.AITChallanNo || '') : '';
                    if (fileUrl) {
                        return '<a href="' + fileUrl + '" target="_blank" class="text-primary text-decoration-underline fw-semibold small" title="Challan: ' + (challanNo || 'View') + '"><i class="fas fa-file-pdf text-danger me-1"></i>' + (challanNo || 'View') + '</a>';
                    }
                    return challanNo ? ('<span class="small fw-semibold text-secondary">' + challanNo + '</span>') : '<span class="text-muted small">-</span>';
                };
            }

            // Floating Bill List Popover (appended to body to prevent table overflow clipping & z-index/stacking overlap)
            function getFloatingBillListPopover() {
                var $popover = $('#gctl-bill-list-floating-popover');
                if ($popover.length === 0) {
                    $popover = $('<div id="gctl-bill-list-floating-popover" class="shadow-lg" style="display:none; position:fixed; z-index:99999999; background:#ffffff; border:1px solid #cbd5e1; border-radius:6px; max-height:240px; overflow-y:auto; padding:6px 10px; font-size:11.5px; text-align:left; min-width:220px; box-shadow:0 10px 25px -5px rgba(0,0,0,0.3), 0 8px 10px -6px rgba(0,0,0,0.2) !important;"></div>').appendTo('body');
                }
                return $popover;
            }

            // Toggle bill list popover
            $("body").off('click', '.js-toggle-bill-list').on('click', '.js-toggle-bill-list', function (e) {
                e.stopPropagation();
                var btn = this;
                var $btn = $(btn);
                var $popover = getFloatingBillListPopover();

                // If clicking the same button that is currently open, toggle off
                if ($popover.is(':visible') && $popover.data('trigger-btn') === btn) {
                    $popover.hide().removeData('trigger-btn');
                    return;
                }

                // Extract bills
                var bills = [];
                var rawJson = $btn.attr('data-bills-json');
                if (rawJson) {
                    try {
                        bills = JSON.parse(decodeURIComponent(rawJson));
                    } catch (err) { }
                }
                if (!bills || bills.length === 0) {
                    var rawAttr = $btn.attr('data-bills');
                    if (rawAttr) {
                        bills = rawAttr.split('|||');
                    } else {
                        var $menu = $btn.siblings('.bill-list-popover-menu');
                        if ($menu.length) {
                            bills = $menu.find('div').map(function () { return $(this).text().trim(); }).get();
                        }
                    }
                }

                if (!bills || bills.length === 0) {
                    return;
                }

                var contentHtml = '<div class="d-flex justify-content-between align-items-center pb-1 mb-2 border-bottom bg-light px-2 py-1 rounded" style="margin:-6px -10px 6px -10px;">' +
                                  '<span class="fw-bold text-dark" style="font-size:11.5px;"><i class="fas fa-file-invoice text-primary me-1"></i>Invoices (' + bills.length + ')</span>' +
                                  '<span class="js-close-bill-popover text-muted ms-2" style="cursor:pointer; font-size:15px; line-height:1; font-weight:bold;" title="Close">&times;</span>' +
                                  '</div>' +
                                  '<div class="bill-list-items" style="max-height:180px; overflow-y:auto;">';

                bills.forEach(function (b) {
                    contentHtml += '<div class="py-1 border-bottom text-dark fw-semibold d-flex align-items-center" style="font-family:monospace; font-size:11.5px; white-space:nowrap;">' +
                                   '<i class="fas fa-file-alt text-secondary me-2 small"></i>' +
                                   $('<div>').text(b).html() +
                                   '</div>';
                });
                contentHtml += '</div>';

                $popover.html(contentHtml).data('trigger-btn', btn);

                // Position calculation relative to viewport
                var rect = btn.getBoundingClientRect();
                $popover.css({ display: 'block', visibility: 'hidden', top: 0, left: 0 });
                var popWidth = $popover.outerWidth() || 220;
                var popHeight = $popover.outerHeight() || 180;

                var left = rect.left + (rect.width / 2) - (popWidth / 2);
                if (left < 10) left = 10;
                if (left + popWidth > window.innerWidth - 10) {
                    left = window.innerWidth - popWidth - 10;
                }

                var top = rect.bottom + 4;
                // If it goes past bottom of viewport and fits above, flip to top
                if (top + popHeight > window.innerHeight - 10 && (rect.top - popHeight - 4) > 10) {
                    top = rect.top - popHeight - 4;
                }

                $popover.css({
                    top: Math.round(top) + 'px',
                    left: Math.round(left) + 'px',
                    visibility: 'visible'
                });
            });

            // Close popover when clicking anywhere outside
            $(document).on('click', function (e) {
                var $popover = $('#gctl-bill-list-floating-popover');
                if ($popover.is(':visible')) {
                    if (!$(e.target).closest('#gctl-bill-list-floating-popover, .js-toggle-bill-list').length) {
                        $popover.hide().removeData('trigger-btn');
                    }
                }
            });

            // Close popover on close button click
            $("body").off('click', '.js-close-bill-popover').on('click', '.js-close-bill-popover', function (e) {
                e.stopPropagation();
                $('#gctl-bill-list-floating-popover').hide().removeData('trigger-btn');
            });

            // Close popover on window scroll, resize, or table scroll
            $(window).on('scroll resize', function () {
                $('#gctl-bill-list-floating-popover').hide().removeData('trigger-btn');
            });
            $("body").on('scroll', '.dataTables_scrollBody, .table-responsive, .custom-grid-card', function () {
                $('#gctl-bill-list-floating-popover').hide().removeData('trigger-btn');
            });
            $(document).on('draw.dt', function () {
                $('#gctl-bill-list-floating-popover').hide().removeData('trigger-btn');
            });

            //#region Cash / Bank Account Handling
            function loadCashBankAccounts(modeCode, selectedValue) {
                modeCode = modeCode || $('#PaymentModeCode').val() || '001';
                var isCash = (modeCode === '001' || modeCode.toLowerCase() === 'cash');

                if (isCash) {
                    $('#lblDepositedAC').text('Cash Account');
                    $('#BankFeeOnlineCharge').val('').prop('readonly', true).addClass('bg-light');
                } else {
                    $('#lblDepositedAC').text('Bank Account');
                    $('#BankFeeOnlineCharge').prop('readonly', false).removeClass('bg-light');
                }

                $.ajax({
                    url: base + '/GetCashBankAccounts',
                    type: 'GET',
                    data: { paymentModeCode: modeCode },
                    success: function (res) {
                        var $ddl = $('#DepositedACNo');
                        $ddl.empty();
                        $ddl.append($('<option>', { value: '', text: isCash ? '-- Select Cash A/C --' : '-- Select Bank A/C --' }));
                        if (res && res.success && res.data) {
                            $.each(res.data, function (i, item) {
                                var opt = $('<option>', { value: item.code, text: item.name });
                                if (selectedValue && selectedValue === item.code) {
                                    opt.prop('selected', true);
                                }
                                $ddl.append(opt);
                            });
                        }
                        if (!selectedValue && res && res.data && res.data.length === 1) {
                            selectedValue = res.data[0].code;
                            $ddl.val(selectedValue);
                        }
                        // Reinitialize custom dropdown plugin so new options are displayed
                        if (typeof window.reinitCustomDropdownById === 'function') {
                            window.reinitCustomDropdownById('DepositedACNo');
                        } else if (typeof window.reinitById === 'function') {
                            window.reinitById('DepositedACNo');
                        }

                        if (selectedValue) {
                            if (typeof window.setCustomDropdownValue === 'function') {
                                var selText = $ddl.find('option:selected').text();
                                window.setCustomDropdownValue('DepositedACNo', selectedValue, selText);
                            } else if (window.setSelect) {
                                window.setSelect('#DepositedACNo', selectedValue);
                            } else {
                                $ddl.val(selectedValue).trigger('change');
                            }
                        }
                        voucher.queue();
                    },
                    error: function (err) {
                        console.error('Error loading cash/bank accounts', err);
                    }
                });
            }

            $(document).on('input change', '#Amount, #AIT, #AITChallanNo, #BankFeeOnlineCharge, #PaymentReceiveDate, #DepositedACNo, #AgainstBillList, #DueInvoices-grid input', function () { voucher.queue(); });

            $(document).on('change', '#PaymentModeCode', function () {
                var mode = $(this).val();
                loadCashBankAccounts(mode);
            });

            // Initial load of cash/bank accounts
            loadCashBankAccounts($('#PaymentModeCode').val() || '001');
            //#endregion

            // Listen for DataTables error event to log safely without alerting user
            $(settings.customerGridSelector + ', ' + settings.receivedGridSelector + ', ' + settings.dueInvoicesGridSelector).on('error.dt', function (e, dtSettings, techNote, message) {
                console.warn('DataTables warning suppressed:', message);
            });

            // Initialize top CustomerList grid if not already initialized
            if ($.gctlGrid) {
                if (!$.fn.DataTable || !$.fn.DataTable.isDataTable(settings.customerGridSelector)) {
                    var isLaptop = window.innerWidth <= 1600 || (window.screen && window.screen.availWidth <= 1600);
                    var defaultPageLen = isLaptop ? 5 : 10;
                    $.gctlGrid.initFromModel({
                        gridId: settings.customerGridId,
                        pageLength: defaultPageLen,
                        extraOptions: { searchDelay: 450 },
                        ajaxData: function (d) {
                            d.customerId = editCustomerFilterId;        // while editing: only this customer
                            delete d.columns;
                        }
                    });
                }

                if (!$.fn.DataTable || !$.fn.DataTable.isDataTable(settings.dueInvoicesGridSelector)) {
                    $.gctlGrid.initFromModel({
                        gridId: settings.dueInvoicesGridId,
                        extraOptions: { searchDelay: 450, ordering: false },
                        ajaxData: function (d) {
                            d.customerId = $('#CustomerId').val() || '';
                            d.paymentId = due.paymentId;
                            delete d.columns;
                        },
                        onLoaded: function (json) {
                            due.count = (json && json.recordsTotal) || 0;
                            due.total = Number((json && json.totalDue) || 0);
                            $('#dueTotalAmount').text(formatCurrency(json && json.totalAmount));
                            $('#dueTotalDue').text(formatCurrency(due.total));
                            showDueCount();
                        }
                    });
                }

                // Initialize bottom PaymentReceivedHistory grid automatically
                if (!$.fn.DataTable || !$.fn.DataTable.isDataTable(settings.receivedGridSelector)) {
                    $.gctlGrid.initFromModel({
                        gridId: settings.receivedGridId,
                        extraOptions: { searchDelay: 450 },
                        ajaxData: function (d) {
                            d.fromDate = $('#filterFromDate').val();
                            d.toDate = $('#filterToDate').val();
                            delete d.columns;
                        }
                    });
                }
            }

            // Initialize custom-datepicker if needed (avoid altInput reinitialization)
            if (window.custom_Datepicker && window.custom_Datepicker.init) {
                $('input.custom-datepicker:not(.flatpickr-alt-input):not([type="hidden"])').each(function () {
                    window.custom_Datepicker.init(this);
                });
            }

            // Initialize custom-select-single (customDropdownSingle from custom-select-2.js)
            if (window.initCustomDropdowns) {
                window.initCustomDropdowns(settings.formContainer || document, false);
            }

            // Clear any hardcoded inline width on Against/Bill List so CSS layout takes full width
            function alignAgainstBillWidth() {
                var $input = $('#AgainstBillList');
                if (!$input.length) return;
                var el = $input[0];
                el.style.removeProperty('width');
                el.style.removeProperty('max-width');
                el.style.removeProperty('position');
                el.style.removeProperty('z-index');
            }

            alignAgainstBillWidth();
            setTimeout(alignAgainstBillWidth, 50);
            setTimeout(alignAgainstBillWidth, 150);
            setTimeout(alignAgainstBillWidth, 300);
            setTimeout(alignAgainstBillWidth, 600);
            $(window).on('resize orientationchange', alignAgainstBillWidth);

            if (window.ResizeObserver) {
                var formEl = document.querySelector('.js-PaymentReceiveEntry-form-container') || document.querySelector('#PaymentReceiveEntry-form');
                if (formEl) {
                    var ro = new ResizeObserver(function () {
                        alignAgainstBillWidth();
                    });
                    ro.observe(formEl);
                }
            }

            //#region Date Formatting Utilities
            function formatDateForInput(dateVal) {
                if (!dateVal) return '';
                var d = (dateVal instanceof Date) ? dateVal : new Date(dateVal);
                if (isNaN(d.getTime())) return String(dateVal);
                var year = d.getFullYear();
                var month = ('0' + (d.getMonth() + 1)).slice(-2);
                var day = ('0' + d.getDate()).slice(-2);
                return `${year}-${month}-${day}`;
            }

            function setDatepickerVal(selector, val) {
                var $el = $(selector);
                if (!$el.length) return;

                if (!val) {
                    var fp = $el.data('customFpInstance') || ($el[0] ? $el[0]._flatpickr : null);
                    if (fp) {
                        fp.clear();
                    } else {
                        $el.val('');
                    }
                    return;
                }

                // Ensure flatpickr is initialized on the element
                if (!$el.data('customFpInstance') && window.custom_Datepicker && window.custom_Datepicker.init) {
                    window.custom_Datepicker.init($el[0]);
                }

                var dateObj = null;
                var dateIso = '';
                var dateDisplay = '';

                if (val instanceof Date) {
                    dateObj = val;
                } else {
                    var s = String(val).trim();
                    if (s.includes('T')) s = s.split('T')[0];
                    // Check DD/MM/YYYY
                    var dmyMatch = s.match(/^(\d{1,2})[\/\-](\d{1,2})[\/\-](\d{4})/);
                    if (dmyMatch) {
                        dateObj = new Date(parseInt(dmyMatch[3], 10), parseInt(dmyMatch[2], 10) - 1, parseInt(dmyMatch[1], 10));
                    } else {
                        var parsed = new Date(s);
                        if (!isNaN(parsed.getTime())) {
                            dateObj = parsed;
                        }
                    }
                }

                if (dateObj && !isNaN(dateObj.getTime())) {
                    var year = dateObj.getFullYear();
                    var month = ('0' + (dateObj.getMonth() + 1)).slice(-2);
                    var day = ('0' + dateObj.getDate()).slice(-2);
                    dateIso = `${year}-${month}-${day}`;
                    dateDisplay = `${day}/${month}/${year}`;
                } else {
                    dateIso = String(val);
                    dateDisplay = String(val);
                }

                $el.val(dateIso);
                $el.attr('value', dateIso);

                var fp = $el.data('customFpInstance') || ($el[0] ? $el[0]._flatpickr : null);
                if (fp) {
                    try {
                        if (dateObj && !isNaN(dateObj.getTime())) {
                            fp.setDate(dateObj, false);
                        } else {
                            fp.setDate(dateIso, false);
                        }
                    } catch (e) { }

                    if (fp.altInput && dateDisplay) {
                        fp.altInput.value = dateDisplay;
                    }
                } else if (window.setDate) {
                    try {
                        window.setDate(selector, dateObj || dateIso);
                    } catch (e) {
                        $el.val(dateIso);
                    }
                }

                // Direct DOM update on visible input next to hidden input
                var nextInp = $el.next('input')[0];
                if (nextInp && (nextInp.classList.contains('input') || nextInp.classList.contains('flatpickr-alt-input') || nextInp.classList.contains('custom-datepicker'))) {
                    nextInp.value = dateDisplay;
                }
            }

            function ensureDefaultDates(force) {
                var isEdit = ($('#Tc').val() && parseInt($('#Tc').val()) > 0);
                var today = new Date();
                if (!isEdit || force) {
                    setDatepickerVal('#PaymentReceiveDate', today);
                    setDatepickerVal('#MrDate', today);
                }
                if ($('#filterToDate').length && !$('#filterToDate').val()) {
                    setDatepickerVal('#filterToDate', today);
                }
            }

            // Ensure Money Receipt Date, Payment Receive Date & To Date default to current date
            ensureDefaultDates();
            setTimeout(ensureDefaultDates, 50);
            setTimeout(ensureDefaultDates, 150);
            setTimeout(ensureDefaultDates, 300);
            setTimeout(ensureDefaultDates, 600);

            function formatCurrency(val) {
                if (val === null || val === undefined || val === '') return '0.00';
                var num = parseFloat(val);
                return isNaN(num) ? '0.00' : num.toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
            }
            //#endregion

            //#region Top Grid: Customer Click / Selection
            // Listen for click on Customer ID link (.js-select-customer)
            $("body").off('click', '.js-select-customer').on('click', '.js-select-customer', function (e) {
                e.preventDefault();
                var clickedId = $(this).data('id') || $(this).text().trim();
                var $row = $(this).closest('tr');
                selectCustomerFromRow($row, clickedId);
            });

            // Also allow clicking anywhere on the row in CustomerList-grid
            $("body").off('click', '#CustomerList-grid tbody tr').on('click', '#CustomerList-grid tbody tr', function (e) {
                if ($(e.target).is('button, a')) return;
                var $link = $(this).find('a.js-select-customer, a[data-id]');
                var clickedId = $link.length ? ($link.data('id') || $link.text().trim()) : '';
                selectCustomerFromRow($(this), clickedId);
            });

            // Maintain selected row highlight across pagination and search
            $('#CustomerList-grid').on('draw.dt', function () {
                syncCustomerGridSelection();
            });

            function syncCustomerGridSelection() {
                var currentId = $('#CustomerId').val();
                if (!currentId) {
                    $('#CustomerList-grid tbody tr').removeClass('selected-row is-selected table-active');
                    return;
                }
                $('#CustomerList-grid tbody tr').each(function () {
                    var $r = $(this);
                    var rowId = '';
                    if ($.fn.DataTable && $.fn.DataTable.isDataTable(settings.customerGridSelector)) {
                        var d = $(settings.customerGridSelector).DataTable().row($r).data();
                        if (d) {
                            rowId = d.customerId || d.CustomerID || '';
                        }
                    }
                    if (!rowId) {
                        var $link = $r.find('a.js-select-customer, a[data-id]');
                        rowId = $link.length ? ($link.data('id') || $link.text().trim()) : '';
                    }
                    if (!rowId) {
                        rowId = $r.find('td:first-child').text().trim();
                    }
                    if (rowId && rowId === currentId) {
                        $r.addClass('selected-row is-selected table-active');
                    } else {
                        $r.removeClass('selected-row is-selected table-active');
                    }
                });
            }

            function selectCustomerFromRow($row, passedCustomerId) {
                if (!$row || $row.length === 0) return;

                // Highlight selected row
                $('#CustomerList-grid tbody tr').removeClass('selected-row is-selected table-active bg-primary-subtle');
                $row.addClass('selected-row is-selected table-active');

                var rowData = null;
                if ($.fn.DataTable && $.fn.DataTable.isDataTable(settings.customerGridSelector)) {
                    rowData = $(settings.customerGridSelector).DataTable().row($row).data();
                }

                var customerId = passedCustomerId || '';
                var customerName = '';
                var customerAddress = '';

                if (rowData) {
                    if (!customerId) {
                        customerId = rowData.customerId || rowData.CustomerID || rowData.customerID || '';
                    }
                    customerName = rowData.customerName || rowData.CustomerName || '';
                    customerAddress = rowData.customerAddress || rowData.CustomerAddress || '';
                }

                if (!customerId) {
                    var $cells = $row.find('td');
                    var $link = $cells.find('a.js-select-customer, a[data-id]');
                    if ($link.length) {
                        customerId = $link.data('id') || $link.text().trim();
                    }
                    if (!customerId) {
                        customerId = $cells.eq(1).text().trim() || $cells.eq(0).text().trim();
                    }
                    if (!customerName) customerName = $cells.eq(2).text().trim() || $cells.eq(1).text().trim();
                    if (!customerAddress) customerAddress = $cells.eq(3).text().trim() || $cells.eq(2).text().trim();
                }

                if (!customerId) return;

                // Populate Main Information fields
                $('#CustomerId').val(customerId);
                $('#CustomerNameDisplay').val(customerName);
                $('#BillingAddressDisplay').text(customerAddress || '').attr('title', customerAddress || '');
                $('#BillingAddressHidden').val(customerAddress || '');

                // Ensure Payment Receive Date & Money Receipt Date always default to current date
                var isEditMode = ($('#Tc').val() && parseInt($('#Tc').val()) > 0);
                if (!isEditMode) {
                    var today = new Date();
                    setDatepickerVal('#PaymentReceiveDate', today);
                    setDatepickerVal('#MrDate', today);
                }

                // Reset bill & payment selection
                $('#AgainstBillList').val('');
                $('#Amount').val('');
                $('#SelectedInvoicesJson').val('[]');

                // Load Due Invoices for this customer
                loadDueInvoices('');
            }
            //#endregion

            //#region Due Invoices (paged in SQL: only the visible page is in the browser)
            var dueGrid = function () { return $(settings.dueInvoicesGridSelector).DataTable(); };

            function setDueMode(mode, keepTicks) {
                due.mode = mode;
                if (!keepTicks) due.ticked = {};
                due.settled = 0;
                if (mode !== 'ticked') $('#SelectedInvoicesJson').val('[]');
                $('#dueAsAdvance').prop('checked', mode === 'advance');
            }

            // Part of the amount that goes to this bill. DueBefore is the due of all older bills.
            function settledNow(row) {
                if (due.mode !== 'auto' || !row) return 0;
                var left = (parseFloat($('#Amount').val()) || 0) - Number(row.dueBefore || 0);
                return left <= 0 ? 0 : Math.min(Math.round(left * 100) / 100, Number(row.due));
            }

            function showDueCount(settled) {
                if (settled !== undefined) due.settled = settled;
                var n = due.mode === 'auto' ? (due.settled || 0) : Object.keys(due.ticked).length;
                $('#dueInvoicesCountBadge').text(due.count.toLocaleString('en-US') + ' unpaid' + (n ? ', ' + n.toLocaleString('en-US') + (due.mode === 'auto' ? ' settled (oldest first)' : ' selected') : ''));
            }

            function paintDueGrid() {
                var $rows = $(settings.dueInvoicesGridSelector + ' tbody tr'), all = true, any = false;
                $rows.each(function () {
                    var row = dueGrid().row(this).data(), $box = $(this).find('input[type="checkbox"]');
                    if (!row || !$box.length) return;
                    any = true;
                    var on = due.mode === 'auto' ? settledNow(row) > 0 : !!due.ticked[row.billNo];
                    all = all && on;
                    $box.prop({ checked: on, disabled: due.mode === 'advance' });
                    var $td = $(this).toggleClass('selected-row', on).children('td');
                    $td.eq(1).html(window.gctlRenderers.renderDueInvoiceNo(row.billNo, 'display', row));
                    $td.eq(4).html(window.gctlRenderers.renderDueColumn(row.due, 'display', row));
                });
                $('#dueInvoicesCheckAll').prop({ checked: any && all, disabled: due.mode === 'advance' });
            }
            $(settings.dueInvoicesGridSelector).on('draw.dt', paintDueGrid);

            // savedItems: bills of the payment being edited
            function loadDueInvoices(paymentId, savedItems) {
                due.paymentId = paymentId || '';
                setDueMode(!paymentId ? 'auto' : savedItems && savedItems.length ? 'typed' : 'advance');
                (savedItems || []).forEach(function (x) { due.ticked[x.invoiceNo] = Number(x.amount); });
                dueGrid().search('').ajax.reload(function (json) {
                    if (!paymentId) populateAITInvoiceDropdown(json.data, []);
                    voucher.queue();
                });
            }

            function applyTicks() {
                var bills = Object.keys(due.ticked), cents = 0;
                bills.forEach(function (b) { cents += Math.round(due.ticked[b] * 100); });
                setDueMode(bills.length ? 'ticked' : 'auto', true);
                $('#SelectedInvoicesJson').val(JSON.stringify(bills.map(function (b) { return { InvoiceNo: b, Amount: due.ticked[b] }; })));
                $('#AgainstBillList').val(bills.join(', '));
                $('#Amount').val(bills.length ? (cents / 100).toFixed(2) : '');
                if (bills.length) populateAITInvoiceDropdown(bills, $('#AITInvoiceNo').val());
                showDueCount();
                paintDueGrid();
                voucher.queue();
            }

            $(document).on('change', settings.dueInvoicesGridSelector + ' tbody input[type="checkbox"]', function () {
                var row = dueGrid().row($(this).closest('tr')).data();
                if (!row) return;
                if (due.mode === 'auto') due.ticked = {};
                if (this.checked) due.ticked[row.billNo] = Number(row.due); else delete due.ticked[row.billNo];
                applyTicks();
            });

            // Select all: every unpaid bill of the customer, not only this page. With a search: the bills found on this page.
            $('body').off('click', '#dueInvoicesCheckAll').on('click', '#dueInvoicesCheckAll', function () {
                var on = this.checked;
                if (!dueGrid().search()) {
                    setDueMode('auto');
                    $('#AgainstBillList').val('');
                    $('#Amount').val(on && due.total > 0 ? due.total.toFixed(2) : '');
                    showDueCount(on ? due.count : 0);
                    paintDueGrid();
                    voucher.queue();
                    return;
                }
                if (due.mode === 'auto') due.ticked = {};
                dueGrid().rows({ page: 'current' }).data().each(function (row) {
                    if (on) due.ticked[row.billNo] = Number(row.due); else delete due.ticked[row.billNo];
                });
                applyTicks();
            });

            $(document).on('change', '#dueAsAdvance', function () {
                setDueMode(this.checked ? 'advance' : 'auto');
                $('#AgainstBillList').val('');
                showDueCount();
                paintDueGrid();
                voucher.queue();
            });

            $('body').off('input change', '#Amount').on('input change', '#Amount', function () {
                if (due.mode === 'auto') paintDueGrid();
            });

            // The journal preview tells which bills the amount settles
            window.showAllocatedBills = function (r) {
                if (due.mode !== 'auto') return;
                $('#AgainstBillList').val(r && r.success ? r.bills || '' : '');
                showDueCount(r && r.success ? r.billCount : 0);
                if (r && r.success && r.billCount > 0 && r.billCount <= 25) populateAITInvoiceDropdown(r.bills.split(', '), $('#AITInvoiceNo').val());
            };

            function populateAITInvoiceDropdown(invoices, selectedVals) {
                var $sel = $('#AITInvoiceNo');
                if (!$sel.length) return;

                var selectedArray = [];
                if (selectedVals !== undefined && selectedVals !== null) {
                    if (Array.isArray(selectedVals)) {
                        selectedArray = selectedVals.map(function (s) { return String(s).trim(); }).filter(Boolean);
                    } else if (typeof selectedVals === 'string' && selectedVals.trim() !== '') {
                        selectedArray = selectedVals.split(/[\r\n,;]+/).map(function (s) { return s.trim(); }).filter(Boolean);
                    }
                }

                var uniqueInvoices = [];
                var seen = {};

                function addInvoice(no) {
                    no = String(no || '').trim();
                    if (no && !seen[no]) {
                        seen[no] = true;
                        uniqueInvoices.push(no);
                    }
                }

                // Ensure all selected values are always in options
                selectedArray.forEach(addInvoice);

                // Cap options at max 200 items to prevent UI freeze from generating thousands of DOM nodes
                var maxOptions = 200;
                if (Array.isArray(invoices)) {
                    for (var i = 0; i < invoices.length && uniqueInvoices.length < maxOptions; i++) {
                        var inv = invoices[i];
                        var no = typeof inv === 'string' ? inv : (inv.billNo || inv.invoiceNo || inv.BillNo || '');
                        addInvoice(no);
                    }
                }

                // Build clean options (NO empty option!)
                var optionsHtml = '';
                uniqueInvoices.forEach(function (no) {
                    var isSel = selectedArray.indexOf(no) !== -1 ? ' selected="selected"' : '';
                    optionsHtml += '<option value="' + no + '"' + isSel + '>' + no + '</option>';
                });

                $sel.html(optionsHtml);

                if (window.reinitById) {
                    window.reinitById('AITInvoiceNo');
                } else if (window.reinitCustomDropdownById) {
                    window.reinitCustomDropdownById('AITInvoiceNo');
                }

                if (window.setSelect) {
                    window.setSelect('#AITInvoiceNo', selectedArray);
                }
            }

            // Bill numbers typed by hand
            $("body").off('input', '#AgainstBillList').on('input', '#AgainstBillList', function () {
                var bills = ($(this).val() || '').split(/[\r\n,;]+/).map(function (x) { return x.trim(); }).filter(Boolean);
                setDueMode(bills.length ? 'typed' : 'auto');
                if (bills.length) populateAITInvoiceDropdown(bills, $('#AITInvoiceNo').val());
                paintDueGrid();
            });
            //#endregion

            //#region Save (payment, bill allocation and voucher are saved together)
            function executeSave() {
                var formEl = document.getElementById('PaymentReceiveEntry-form') || $(settings.formSelector)[0];
                var formData = new FormData(formEl);

                // Ensure multi-select AITInvoiceNo is formatted as comma-separated string
                var aitVals = $('#AITInvoiceNo').val();
                var aitStr = '';
                if (Array.isArray(aitVals)) {
                    aitStr = aitVals.join(', ');
                } else if (aitVals) {
                    aitStr = String(aitVals);
                }
                formData.set('AITInvoiceNo', aitStr);
                formData.set('AutoAllocate', due.mode === 'auto');

                var fileInput = document.getElementById('AITChallanFile');
                if (fileInput && fileInput.files && fileInput.files.length > 0) {
                    formData.set('AITChallanFile', fileInput.files[0]);
                }

                var url = $(settings.formSelector).attr("action") || saveUrl;

                var $submitBtn = $('#btnSubmit, ' + settings.saveSelector);
                var isEdit = ($('#Tc').val() && parseInt($('#Tc').val()) > 0);
                $submitBtn.prop('disabled', true).html('<i class="fa fa-spinner fa-spin me-1"></i> ' + (isEdit ? 'Updating...' : 'Submitting...'));

                $.ajax({
                    url: url,
                    method: "POST",
                    data: formData,
                    processData: false,
                    contentType: false,
                    success: function (response) {
                        $submitBtn.prop('disabled', false).html('<i class="far fa-save me-1 text-primary"></i> Submit');

                        if (response.isSuccess) {
                            toastr.success($('<i>').text(response.message).html() + '<br><u>View voucher</u>', null, { timeOut: 8000, onclick: function () { voucher.show(response.lastCode); } });

                            // Reload customer list grid
                            reloadCustomerGrid();

                            // Reload bottom grid
                            reloadReceivedGrid();

                            // Reset form
                            resetForm();
                        } else {
                            toastr.error(response.message || "Failed to save record.");
                            if (isEdit) {
                                $submitBtn.html('<i class="fas fa-edit me-1 text-primary"></i> Update');
                            }
                        }
                    },
                    error: function (xhr) {
                        $submitBtn.prop('disabled', false).html(isEdit ? '<i class="fas fa-edit me-1 text-primary"></i> Update' : '<i class="far fa-save me-1 text-primary"></i> Submit');
                        var msg = "An error occurred while saving.";
                        try {
                            var err = JSON.parse(xhr.responseText);
                            if (err && err.message) msg = err.message;
                        } catch (e) { }
                        toastr.error(msg);
                    }
                });
            }

            // Click: Submit Button
            $("body").off("click", settings.saveSelector).on("click", settings.saveSelector, function (e) {
                e.preventDefault();
                if (validatePaymentForm()) executeSave();
            });

            function validatePaymentForm() {
                var customerId = $('#CustomerId').val();
                if (!customerId || customerId.trim() === '') {
                    toastr.warning('Please select a Customer from the top customer list.');
                    $('#CustomerList-grid').focus();
                    return false;
                }

                var amount = $('#Amount').val();
                if (!amount || parseFloat(amount) <= 0 || isNaN(parseFloat(amount))) {
                    toastr.warning('Please enter a valid Payment Amount greater than 0.');
                    $('#Amount').focus();
                    return false;
                }

                return true;
            }
            //#endregion

            //#region Bottom Filter By: Auto reload on date change (debounced)
            var filterDebounceTimer = null, lastPeriod = '';
            function reloadReceivedGridWithDates() {
                clearTimeout(filterDebounceTimer);
                filterDebounceTimer = setTimeout(function () {
                    var period = $('#filterFromDate').val() + '|' + $('#filterToDate').val();
                    if (period === lastPeriod) return;
                    lastPeriod = period;
                    $(settings.receivedGridSelector).DataTable().ajax.reload();
                }, 150);
            }

            // Auto reload when date changes
            $('#filterFromDate, #filterToDate').on('change', function () {
                reloadReceivedGridWithDates();
            });

            // Also support flatpickr altInput change
            setTimeout(function () {
                $('#filterFromDate, #filterToDate').each(function () {
                    var fp = $(this).data('customFpInstance');
                    if (fp) {
                        var origChange = fp.config.onChange;
                        fp.config.onChange = function (selectedDates, dateStr, instance) {
                            if (origChange) origChange(selectedDates, dateStr, instance);
                            reloadReceivedGridWithDates();
                        };
                    }
                });
            }, 300);
            //#endregion

            //#region Edit (Load from Bottom Grid)
            $("body").off('click', '.js-PaymentReceiveEntry-edit, #PaymentReceivedHistory-grid tbody tr td:nth-child(2) a')
                .on('click', '.js-PaymentReceiveEntry-edit, #PaymentReceivedHistory-grid tbody tr td:nth-child(2) a', function (e) {
                e.preventDefault();
                var id = $(this).data('id') || $(this).attr('data-id') || $(this).text().trim();
                if (!id) {
                    var $row = $(this).closest('tr');
                    if ($.fn.DataTable && $.fn.DataTable.isDataTable(settings.receivedGridSelector)) {
                        var rowData = $(settings.receivedGridSelector).DataTable().row($row).data();
                        if (rowData) {
                            id = rowData.paymentReceiveId || rowData.PaymentReceiveId || '';
                        }
                    }
                }
                if (!id) return;

                $.ajax({
                    url: base + '/GetById',
                    type: 'GET',
                    data: { code: id },
                    success: function (data) {
                        if (data) {
                            $('#Tc').val(data.tc || '');
                            $('#PaymentReceiveId').val(data.paymentReceiveId || '');

                            if (data.paymentReceiveDate) {
                                setDatepickerVal('#PaymentReceiveDate', formatDateForInput(data.paymentReceiveDate));
                            }

                            $('#CustomerId').val(data.customerId || '');
                            $('#CustomerNameDisplay').val(data.customerName || '');
                            $('#BillingAddressDisplay').text(data.billingAddress || '').attr('title', data.billingAddress || '');
                            $('#BillingAddressHidden').val(data.billingAddress || '');
                            $('#AgainstBillList').val(data.againstBillList || '');
                            alignAgainstBillWidth();
                            editCustomerFilterId = data.customerId || '';
                            if ($.fn.DataTable && $.fn.DataTable.isDataTable(settings.customerGridSelector)) {
                                $(settings.customerGridSelector).DataTable().draw();
                            }
                            syncCustomerGridSelection();

                            $('#MrNo').val(data.mrNo || '');
                            if (data.mrDate) {
                                setDatepickerVal('#MrDate', formatDateForInput(data.mrDate));
                            }
                            $('#Amount').val(data.amount != null ? Number(data.amount).toFixed(2) : '');
                            $('#BankFeeOnlineCharge').val(data.bankFeeOnlineCharge != null ? Number(data.bankFeeOnlineCharge).toFixed(2) : '');
                            $('#Remarks').val(data.remarks || '');

                            // AIT fields
                            $('#AIT').val(data.ait != null ? Number(data.ait).toFixed(2) : '0.00');
                            $('#AITChallanNo').val(data.aitChallanNo || '');
                            $('#AITChallanUpload').val(data.aitChallanUpload || '');
                            if (data.aitChallanUpload) {
                                if ($('#AITChallanFileLink').length === 0) {
                                    $('#AITChallanFile').after('<a href="' + data.aitChallanUpload + '" target="_blank" class="btn btn-xs btn-outline-info text-nowrap py-1 px-2 ms-1" id="AITChallanFileLink" title="View Uploaded Challan"><i class="fas fa-file-download"></i> View</a>');
                                } else {
                                    $('#AITChallanFileLink').attr('href', data.aitChallanUpload).show();
                                }
                            } else {
                                $('#AITChallanFileLink').hide();
                            }

                            if (window.setSelect) {
                                if (data.paymentTypeId) window.setSelect('#PaymentTypeId', data.paymentTypeId);
                                if (data.paymentModeCode) window.setSelect('#PaymentModeCode', data.paymentModeCode);
                                window.setSelect('#Receivedby', data.receivedby || '');
                            } else {
                                if (data.paymentTypeId) $('#PaymentTypeId').val(data.paymentTypeId).trigger('change');
                                if (data.paymentModeCode) $('#PaymentModeCode').val(data.paymentModeCode).trigger('change');
                                $('#Receivedby').val(data.receivedby || '').trigger('change');
                            }

                            if (data.creationDate) {
                                $('#creationDateSpan').text(data.creationDate);
                            }
                            if (data.lastUpdateDate) {
                                $('#modifyDateSpan').text(data.lastUpdateDate);
                            }

                            // Voucher No & Deposited Account
                            if (data.voucherNo) {
                                $('#VoucherNo').val(data.voucherNo);
                                $('#VoucherNoDisplay').val(data.voucherNo);
                                $('#voucherStatusBadge').html('<i class="fas fa-check-circle text-success" title="Posted Journal Voucher"></i>');
                            } else {
                                $('#VoucherNo').val('');
                                $('#VoucherNoDisplay').val('Auto-generated on save');
                                $('#voucherStatusBadge').html('<i class="fas fa-file-invoice text-secondary"></i>');
                            }

                            loadCashBankAccounts(data.paymentModeCode || '001', data.depositedACNo || '');

                            var savedAit = (data.aitInvoiceNo || '').split(/[\r\n,;]+/).map(function (s) { return s.trim(); }).filter(Boolean);

                            var savedBills = data.invoiceItems || [];
                            populateAITInvoiceDropdown(savedBills, savedAit);
                            loadDueInvoices(data.paymentReceiveId, savedBills);

                            // Change button to Update
                            $('#btnSubmit, .js-PaymentReceiveEntry-save').html('<i class="fas fa-edit me-1 text-primary"></i> Update');

                            // Set delete button data-id
                            $(settings.deleteSelector).data('id', data.paymentReceiveId);

                            // Scroll smoothly to Main Information
                            $('html, body').animate({
                                scrollTop: $('.main-info-fieldset').offset().top - 80
                            }, 400);
                        }
                    },
                    error: function () {
                        toastr.error('Failed to load payment receive details.');
                    }
                });
            });
            //#endregion

            //#region Clear & Reset
            $("body").off('click', settings.clearSelector).on('click', settings.clearSelector, function (e) {
                e.preventDefault();
                resetForm();
            });

            function resetForm() {
                $('#Tc, #PaymentReceiveId, #MrNo').val('');
                $('#CustomerId').val('');
                $('#CustomerNameDisplay').val('');
                $('#BillingAddressDisplay').text('').attr('title', '');
                $('#BillingAddressHidden').val('');
                $('#AgainstBillList').val('');
                editCustomerFilterId = '';
                syncCustomerGridSelection();
                reloadCustomerGrid();
                if (window.setSelect) {
                    window.setSelect('#PaymentTypeId', '01');
                    window.setSelect('#PaymentModeCode', '001');
                    window.setSelect('#Receivedby', '');
                } else {
                    $('#PaymentTypeId').val('01').trigger('change');
                    $('#PaymentModeCode').val('001').trigger('change');
                    $('#Receivedby').val('').trigger('change');
                }
                setDatepickerVal('#PaymentReceiveDate', new Date());
                setDatepickerVal('#MrDate', new Date());
                $('#Amount').val('');
                $('#BankFeeOnlineCharge').val('');
                $('#AIT').val('0.00');
                $('#AITChallanNo').val('');
                $('#AITInvoiceNo').empty();
                if (window.clearCustomDropdownById) {
                    window.clearCustomDropdownById('AITInvoiceNo');
                }
                if (window.reinitById) {
                    window.reinitById('AITInvoiceNo');
                } else if (window.reinitCustomDropdownById) {
                    window.reinitCustomDropdownById('AITInvoiceNo');
                }
                $('#AITChallanFile').val('');
                $('#AITChallanUpload').val('');
                $('#AITChallanFileLink').hide();
                $('#Remarks').val('');
                $('#SelectedInvoicesJson').val('[]');
                $('#modifyDateSpan').text('');
                $('#VoucherNo').val('');
                $('#VoucherNoDisplay').val('Auto-generated on save');
                $('#voucherStatusBadge').html('<i class="fas fa-file-invoice text-secondary"></i>');
                loadCashBankAccounts('001');
                alignAgainstBillWidth();

                // Clear Due Invoices
                due.paymentId = '';
                setDueMode('auto');
                dueGrid().search('').ajax.reload();

                voucher.clear();

                // Clear active row highlight
                $('#CustomerList-grid tbody tr').removeClass('table-active bg-primary-subtle');
                $(settings.deleteSelector).data('id', '');
                $('#btnSubmit, .js-PaymentReceiveEntry-save').html('<i class="far fa-save me-1 text-primary"></i> Submit');
            }
            //#endregion

            //#region Delete
            function hideDeleteModal() {
                var $modal = $(settings.deleteModal);
                if ($modal.length === 0) $modal = $("#deleteModal, #delete-modal").first();
                if ($modal.length > 0) {
                    if (typeof bootstrap !== 'undefined' && bootstrap.Modal) {
                        var modalInstance = bootstrap.Modal.getInstance($modal[0]);
                        if (modalInstance) {
                            modalInstance.hide();
                        } else {
                            $modal.modal("hide");
                        }
                    } else {
                        $modal.modal("hide");
                    }
                }
                setTimeout(function () {
                    $('body').removeClass('modal-open').css('overflow', '');
                    $('.modal-backdrop').remove();
                }, 350);
            }

            $("body").off("click", settings.deleteSelector).on("click", settings.deleteSelector, function (e) {
                e.preventDefault();
                selectedItemsToDelete = [];

                // 1. Check bottom grid selection (via DataTables API or DOM checkboxes)
                if ($.fn.DataTable && $.fn.DataTable.isDataTable(settings.receivedGridSelector)) {
                    var dt = $(settings.receivedGridSelector).DataTable();
                    dt.$('tbody input[type="checkbox"]:checked').each(function () {
                        var $chk = $(this);
                        var val = $chk.attr('data-id') || $chk.val();
                        if (!val || val === 'on') {
                            var rowData = dt.row($chk.closest('tr')).data();
                            if (rowData) {
                                val = rowData.paymentReceiveId || rowData.PaymentReceiveId;
                            }
                        }
                        if (val && val !== 'on' && !selectedItemsToDelete.includes(String(val).trim())) {
                            selectedItemsToDelete.push(String(val).trim());
                        }
                    });
                } else {
                    $(settings.receivedGridSelector).find("tbody input[type='checkbox']:checked").each(function () {
                        var $chk = $(this);
                        var val = $chk.attr('data-id') || $chk.val();
                        if (val && val !== 'on' && !selectedItemsToDelete.includes(String(val).trim())) {
                            selectedItemsToDelete.push(String(val).trim());
                        }
                    });
                }

                // 2. If nothing checked in bottom grid, check currently loaded form record
                if (selectedItemsToDelete.length === 0) {
                    var btnId = $(this).data('id') || $(this).attr('data-id');
                    var formId = $("#PaymentReceiveId").val();
                    var tc = $("#Tc").val();
                    var isUpdateMode = $('#btnSubmit, .js-PaymentReceiveEntry-save').text().toLowerCase().includes('update');

                    if (btnId) {
                        selectedItemsToDelete.push(String(btnId).trim());
                    } else if (formId && (tc || isUpdateMode)) {
                        selectedItemsToDelete.push(String(formId).trim());
                    }
                }

                if (selectedItemsToDelete.length > 0) {
                    var count = selectedItemsToDelete.length;
                    var titleText = count > 1
                        ? `Are you sure you want to delete these ${count} records? This process cannot be undone.`
                        : `Are you sure you want to delete payment receive record "${selectedItemsToDelete[0]}"? This process cannot be undone.`;

                    var $modal = $(settings.deleteModal);
                    if ($modal.length === 0) $modal = $("#deleteModal, #delete-modal").first();
                    $modal.find('.modal-title, .title, .confirmation-text, p.title').text(titleText);
                    
                    if (typeof bootstrap !== 'undefined' && bootstrap.Modal) {
                        bootstrap.Modal.getOrCreateInstance($modal[0]).show();
                    } else {
                        $modal.modal("show");
                    }
                } else {
                    toastr.info("Please select a record from the grid or load a record to delete.");
                }
            });

            var deleteConfirmSelectors = "#deleteModal .btn-danger, #deleteModal .js-delete, #deleteModal .js-PaymentReceiveEntry-delete, " + settings.finalDeleteSelector;
            $("body").off("click", deleteConfirmSelectors).on("click", deleteConfirmSelectors, function (e) {
                e.stopPropagation();
                e.preventDefault();
                e.stopImmediatePropagation();

                if (!selectedItemsToDelete || selectedItemsToDelete.length === 0) {
                    hideDeleteModal();
                    return;
                }

                var $btn = $(this);
                var originalHtml = $btn.html();
                $btn.prop('disabled', true).html('<i class="fas fa-spinner fa-spin me-1"></i> Deleting...');

                $.ajax({
                    url: deleteUrl,
                    type: "POST",
                    contentType: "application/json",
                    data: JSON.stringify(selectedItemsToDelete),
                    success: function (res) {
                        hideDeleteModal();
                        $btn.prop('disabled', false).html(originalHtml);

                        if (res.success) {
                            toastr.success(res.message || "Deleted Successfully.");
                            selectedItemsToDelete = [];
                            $('#PaymentReceivedHistory-check-all, ' + settings.receivedGridSelector + ' th input[type="checkbox"]').prop('checked', false);
                            reloadCustomerGrid();
                            reloadReceivedGrid();
                            resetForm();
                            $(settings.deleteSelector).data('id', '');
                        } else {
                            toastr.error(res.message || "Delete Failed.");
                        }
                    },
                    error: function (xhr) {
                        hideDeleteModal();
                        $btn.prop('disabled', false).html(originalHtml);

                        var msg = "An error occurred during deletion.";
                        try {
                            var errRes = JSON.parse(xhr.responseText);
                            if (errRes && errRes.message) msg = errRes.message;
                        } catch (e) { }
                        toastr.error(msg);
                    }
                });
            });
            //#endregion

            //#region Reload Utilities
            function reloadCustomerGrid() {
                $(settings.customerGridSelector).DataTable().ajax.reload(null, false);
            }

            function reloadReceivedGrid() {
                $(settings.receivedGridSelector).DataTable().ajax.reload(null, false);
            }
            //#endregion
        });
    };
})(jQuery);
