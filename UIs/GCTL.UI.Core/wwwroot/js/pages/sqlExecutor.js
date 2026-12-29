(function ($) {
    $(function () {
        var fullObjects = { tables: [], procedures: [], views: [], functions: [] };
        var allObjects = { tables: [], procedures: [], views: [], functions: [] };
        var filterLookups = { customers: [], companies: [], branches: [], customerTypes: [], employees: [], expenseTypes: [], ports: [], jobs: [] };
        var selectedTableContext = null;

        function escapeHtml(val) {
            if (val === null || val === undefined) return '';
            return String(val)
                .replace(/&/g, '&amp;')
                .replace(/</g, '&lt;')
                .replace(/>/g, '&gt;')
                .replace(/"/g, '&quot;')
                .replace(/'/g, '&#39;');
        }

        function setStatus(text, badgeClass) {
            $('#execStatusBadge')
                .removeClass('bg-light bg-success bg-danger bg-warning text-dark text-white')
                .addClass(badgeClass || 'bg-light text-dark')
                .text(text);
        }

        function loadFilterLookups() {
            $.get('/SqlExecutor/GetFilterLookups', function (res) {
                if (res && res.isSuccess) {
                    filterLookups.customers = res.customers || [];
                    filterLookups.companies = res.companies || [];
                    filterLookups.branches = res.branches || [];
                    filterLookups.customerTypes = res.customerTypes || [];
                    filterLookups.employees = res.employees || [];
                    filterLookups.expenseTypes = res.expenseTypes || [];
                    filterLookups.ports = res.ports || [];
                    filterLookups.jobs = res.jobs || [];
                }
            });
        }

        function getLookupForParam(paramName) {
            var n = (paramName || '').replace(/^@/, '').toLowerCase();
            if (n === 'customerids' || n === 'customerid' || n === 'customerno') {
                return { items: filterLookups.customers, multiple: n === 'customerids', label: 'Customer' };
            }
            if (n === 'companycode' || n === 'main_companycode' || n === 'companyid') {
                return { items: filterLookups.companies, multiple: false, label: 'Company' };
            }
            if (n === 'branchcode' || n === 'branchid' || n === 'branchids') {
                return { items: filterLookups.branches, multiple: n === 'branchids', label: 'Branch' };
            }
            if (n === 'customertypeid' || n === 'customertypeids' || n === 'customertype') {
                return { items: filterLookups.customerTypes, multiple: n === 'customertypeids', label: 'Customer Type' };
            }
            if (n === 'employeeid' || n === 'employeeids' || n === 'empid' || n === 'receivedby') {
                return { items: filterLookups.employees, multiple: n === 'employeeids', label: 'Employee' };
            }
            if (n === 'expensetypeid' || n === 'expensetypeids' || n === 'shipmentmodeid' || n === 'shipmentmode') {
                return { items: filterLookups.expenseTypes, multiple: n === 'expensetypeids', label: 'Shipment Mode / Expense Type' };
            }
            if (n === 'portid' || n === 'portnameid' || n === 'portids') {
                return { items: filterLookups.ports, multiple: n === 'portids', label: 'Port' };
            }
            if (n === 'jobno' || n === 'jobnoid' || n === 'jobids') {
                return { items: filterLookups.jobs, multiple: n === 'jobids', label: 'Job No' };
            }
            return null;
        }

        function isDateParam(p) {
            var dt = (p.dataType || '').toLowerCase();
            return dt === 'date' || dt === 'datetime' || dt === 'datetime2' || dt === 'smalldatetime';
        }

        function loadDatabaseObjects() {
            setStatus('Loading objects...', 'bg-warning text-dark');
            $.get('/SqlExecutor/GetDatabaseObjects', function (res) {
                if (res && res.isSuccess) {
                    fullObjects.tables = res.tables || [];
                    fullObjects.procedures = res.procedures || [];
                    fullObjects.views = res.views || [];
                    fullObjects.functions = res.functions || [];
                    applyObjectSet(fullObjects);
                    setStatus('Ready', 'bg-light text-dark');
                } else {
                    setStatus('Error', 'bg-danger text-white');
                    toastr.error(res && res.message ? res.message : 'Failed to load database objects.');
                }
            }).fail(function () {
                setStatus('Error', 'bg-danger text-white');
                toastr.error('Failed to load database objects.');
            });
        }

        function applyObjectSet(objSet) {
            allObjects.tables = objSet.tables || [];
            allObjects.procedures = objSet.procedures || [];
            allObjects.views = objSet.views || [];
            allObjects.functions = objSet.functions || [];
            $('#tablesCount').text(allObjects.tables.length);
            $('#procsCount').text(allObjects.procedures.length);
            $('#viewsCount').text(allObjects.views.length);
            $('#functionsCount').text(allObjects.functions.length);
            populateObjectDropdown(getActiveObjectType());
        }

        function loadScreensAndReports() {
            $.get('/SqlExecutor/GetScreensAndReports', function (res) {
                if (res && res.isSuccess) {
                    var screens = res.screens || [];
                    var reports = res.reports || [];

                    function fillDropdown(id, items, label) {
                        var $dd = $('#' + id);
                        var ph = '-- All ' + label + ' (' + items.length + ') --';
                        var html = '<option value="">' + ph + '</option>';
                        items.forEach(function (s) {
                            var val = s.controllerName + '|' + (s.tableName || '');
                            html += '<option value="' + escapeHtml(val) + '">' + escapeHtml(s.title) + '</option>';
                        });
                        $dd.html(html).attr('data-placeholder', ph).data('placeholder', ph);
                        if (typeof window.reinitCustomDropdownById === 'function') {
                            window.reinitCustomDropdownById(id);
                        }
                    }

                    fillDropdown('screenFilterDropdown', screens, 'Screens');
                    fillDropdown('reportFilterDropdown', reports, 'Reports');
                }
            });
        }

        function getActiveObjectType() {
            if ($('#tab-procs').hasClass('active')) return 'PROCEDURE';
            if ($('#tab-views').hasClass('active')) return 'VIEW';
            if ($('#tab-functions').hasClass('active')) return 'FUNCTION';
            return 'TABLE';
        }

        function populateObjectDropdown(type) {
            var $dd = $('#dbObjectDropdown');
            var items = type === 'PROCEDURE' ? allObjects.procedures
                : (type === 'VIEW' ? allObjects.views
                    : (type === 'FUNCTION' ? allObjects.functions : allObjects.tables));
            var label = type === 'PROCEDURE' ? 'Procedure'
                : (type === 'VIEW' ? 'View'
                    : (type === 'FUNCTION' ? 'Function' : 'Table'));

            var optionsHtml = '<option value="">-- Select ' + label + ' (' + items.length + ') --</option>';
            items.forEach(function (item) {
                var val = type + '|' + item.schema + '|' + item.name;
                optionsHtml += '<option value="' + escapeHtml(val) + '">' + escapeHtml(item.schema + '.' + item.name) + '</option>';
            });

            var ph = '-- Select ' + label + ' (' + items.length + ') --';
            $dd.html(optionsHtml)
                .attr('data-placeholder', ph)
                .data('placeholder', ph);

            if (typeof window.reinitCustomDropdownById === 'function') {
                window.reinitCustomDropdownById('dbObjectDropdown');
            } else if (typeof window.initCustomDropdowns === 'function') {
                window.initCustomDropdowns($dd.parent(), true);
            }
        }

        function loadTableIndexes(schema, name) {
            $.get('/SqlExecutor/GetTableIndexes', { schema: schema, name: name }, function (res) {
                if (res && res.isSuccess) {
                    renderScreenIndexes(res.indexes || []);
                }
            });
        }

        function selectDatabaseObject(schema, name, type) {
            if (type === 'PROCEDURE') {
                $('#screenIndexesCard').addClass('d-none');
                loadProcedureParameters(schema, name);
                var procTab = document.getElementById('mode-proc-tab');
                if (procTab && window.bootstrap) {
                    bootstrap.Tab.getOrCreateInstance(procTab).show();
                }
            } else {
                loadObjectToEditor(schema, name, type);
                if (type === 'TABLE') {
                    loadTableIndexes(schema, name);
                } else {
                    $('#screenIndexesCard').addClass('d-none');
                }
            }
        }

        function loadObjectToEditor(schema, name, type) {
            $.get('/SqlExecutor/GetObjectDefinition', { schema: schema, name: name, type: type }, function (res) {
                if (res && res.isSuccess) {
                    $('#sqlEditor').val(res.script || '');
                    lintSqlAndRenderUnderlines();
                    if (type === 'TABLE') {
                        selectedTableContext = { schema: schema, name: name, columns: res.columns || [] };
                        $('#btnAddTableColumn, #btnInsertTemplate').removeClass('d-none');
                    } else {
                        selectedTableContext = null;
                        $('#btnAddTableColumn, #btnInsertTemplate').addClass('d-none');
                    }
                    var tabEl = document.getElementById('mode-sql-tab');
                    if (tabEl && window.bootstrap) {
                        bootstrap.Tab.getOrCreateInstance(tabEl).show();
                    }
                } else {
                    toastr.error(res && res.message ? res.message : 'Failed to load definition.');
                }
            });
        }

        function loadProcedureParameters(schema, name) {
            $('#selectedProcSchema').val(schema);
            $('#selectedProcName').val(name);
            $('#selectedProcDisplay').val('[' + schema + '].[' + name + ']');
            $('#procParamsContainer').html('<div class="text-muted small">Loading parameters...</div>');

            $.get('/SqlExecutor/GetProcedureParameters', { schema: schema, name: name }, function (res) {
                if (!res || !res.isSuccess) {
                    $('#procParamsContainer').html('<div class="text-danger small">' + escapeHtml(res ? res.message : 'Failed to load parameters.') + '</div>');
                    return;
                }

                var params = res.parameters || [];
                if (params.length === 0) {
                    $('#procParamsContainer').html('<div class="text-muted small">This stored procedure has no parameters. Click <strong>Run Procedure</strong> to execute.</div>');
                    return;
                }

                var html = '<div class="row g-2">';
                params.forEach(function (p, idx) {
                    var pId = 'procParam_' + idx;
                    var nullId = 'procParamNull_' + idx;
                    var isOptional = !!p.hasDefaultValue;
                    var expectsEmpty = !!p.expectsEmptyString;
                    var lookup = getLookupForParam(p.name);
                    var isDate = !lookup && isDateParam(p);
                    var isBit = !lookup && (p.dataType || '').toLowerCase() === 'bit';
                    var isDateUse = !lookup && (p.name || '').replace(/^@/, '').toLowerCase() === 'dateuse';

                    html += '<div class="col-md-6">' +
                        '<div class="d-flex justify-content-between align-items-center mb-1">' +
                        '<label class="small fw-semibold mb-0 font-monospace" for="' + pId + '">' + escapeHtml(p.name) +
                        ' <span class="text-muted">(' + escapeHtml(p.dataType) + (p.isOutput ? ', OUTPUT' : '') + ')</span></label>' +
                        '<div class="form-check form-check-inline mb-0">' +
                        '<input class="form-check-input js-proc-null" type="checkbox" id="' + nullId + '" data-target="#' + pId + '"' + (isOptional ? ' checked' : '') + '>' +
                        '<label class="form-check-label small" for="' + nullId + '">NULL</label>' +
                        '</div>' +
                        '</div>';

                    if (lookup) {
                        var ddClass = lookup.multiple ? 'custom-select-multi' : 'custom-select-single';
                        html += '<select class="form-select form-select-sm js-proc-param ' + ddClass + '" id="' + pId + '" ' +
                            (lookup.multiple ? 'multiple="multiple" ' : '') +
                            'data-placeholder="-- Select ' + escapeHtml(lookup.label) + ' --" ' +
                            'data-name="' + escapeHtml(p.name) + '" data-output="' + (p.isOutput ? '1' : '0') + '" ' +
                            'data-type="' + escapeHtml(p.dataType) + '" data-label="' + escapeHtml(lookup.label) + '" ' +
                            'data-expects-empty="' + (expectsEmpty ? '1' : '0') + '" ' +
                            (isOptional ? 'disabled ' : '') + '>';
                        if (!lookup.multiple) {
                            html += '<option value="">-- Select ' + escapeHtml(lookup.label) + ' (All) --</option>';
                        }
                        lookup.items.forEach(function (it) {
                            html += '<option value="' + escapeHtml(it.code) + '">' + escapeHtml(it.code + ' - ' + it.name) + '</option>';
                        });
                        html += '</select>';
                    } else if (isDateUse) {
                        html += '<select class="form-select form-select-sm js-proc-param custom-select-single" id="' + pId + '" ' +
                            'data-placeholder="-- Select Date Filter (N/Y) --" ' +
                            'data-name="' + escapeHtml(p.name) + '" data-output="' + (p.isOutput ? '1' : '0') + '" ' +
                            'data-type="' + escapeHtml(p.dataType) + '" data-expects-empty="0" ' +
                            (isOptional ? 'disabled ' : '') + '>' +
                            '<option value="N" selected>N (All Dates / No Date Filter)</option>' +
                            '<option value="Y">Y (Filter by FromDate / ToDate)</option>' +
                            '</select>';
                    } else if (isBit) {
                        html += '<select class="form-select form-select-sm js-proc-param custom-select-single" id="' + pId + '" ' +
                            'data-placeholder="-- Select (NULL) --" ' +
                            'data-name="' + escapeHtml(p.name) + '" data-output="' + (p.isOutput ? '1' : '0') + '" ' +
                            'data-type="' + escapeHtml(p.dataType) + '" data-expects-empty="0" ' +
                            (isOptional ? 'disabled ' : '') + '>' +
                            '<option value="">-- NULL --</option>' +
                            '<option value="1">1 (Yes / True)</option>' +
                            '<option value="0">0 (No / False)</option>' +
                            '</select>';
                    } else if (isDate) {
                        html += '<input type="text" class="form-control form-control-sm custom-datepicker js-proc-param" id="' + pId + '" ' +
                            'data-name="' + escapeHtml(p.name) + '" data-output="' + (p.isOutput ? '1' : '0') + '" ' +
                            'data-type="' + escapeHtml(p.dataType) + '" data-expects-empty="0" ' +
                            (isOptional ? 'disabled ' : '') +
                            'placeholder="DD/MM/YYYY (leave empty for NULL)">';
                    } else {
                        html += '<input type="text" class="form-control form-control-sm js-proc-param" id="' + pId + '" ' +
                            'data-name="' + escapeHtml(p.name) + '" data-output="' + (p.isOutput ? '1' : '0') + '" ' +
                            'data-type="' + escapeHtml(p.dataType) + '" data-expects-empty="' + (expectsEmpty ? '1' : '0') + '" ' +
                            (isOptional ? 'disabled ' : '') +
                            'placeholder="' + (expectsEmpty ? 'Leave empty for All or enter value...' : 'Leave empty for NULL or enter value...') + '">';
                    }

                    html += '</div>';
                });
                html += '</div>';
                $('#procParamsContainer').html(html);

                // Initialize project custom dropdowns (custom-select-2.js) on lookup & bit parameters
                if (typeof window.initCustomDropdowns === 'function') {
                    window.initCustomDropdowns('#procParamsContainer', true);
                }

                // Initialize project custom-datepicker on date parameters
                if (window.custom_Datepicker && typeof window.custom_Datepicker.init === 'function') {
                    $('#procParamsContainer input.custom-datepicker:not(.flatpickr-alt-input)').each(function () {
                        window.custom_Datepicker.init(this);
                    });
                }
            });
        }

        function renderExecutionResponse(res) {
            var msgs = (res && res.messages && res.messages.length) ? res.messages.join('\n') : (res && res.message ? res.message : 'Done.');
            $('#execMessagesOutput').text(msgs);
            $('#execTimingSpan').text(res && res.elapsedMs !== undefined ? ('Execution time: ' + res.elapsedMs + ' ms') : '');

            var resultSets = (res && res.resultSets) ? res.resultSets : [];
            $('#resultSetCountBadge').text(resultSets.length);

            if (resultSets.length === 0) {
                if (res && res.outputValues && Object.keys(res.outputValues).length > 0) {
                    var outHtml = '<table class="table table-sm table-bordered mb-0 small"><thead class="table-light"><tr><th>Parameter</th><th>Value</th></tr></thead><tbody>';
                    Object.keys(res.outputValues).forEach(function (k) {
                        var v = res.outputValues[k];
                        outHtml += '<tr><td class="font-monospace">' + escapeHtml(k) + '</td><td>' + (v === null ? '<span class="text-muted fst-italic">NULL</span>' : escapeHtml(v)) + '</td></tr>';
                    });
                    outHtml += '</tbody></table>';
                    $('#res-data-pane').html(outHtml);
                } else {
                    $('#res-data-pane').html('<div class="text-muted small p-2">No tabular rows returned. Check the Messages tab for details.</div>');
                    var msgTab = document.getElementById('res-msg-tab');
                    if (msgTab && window.bootstrap) {
                        bootstrap.Tab.getOrCreateInstance(msgTab).show();
                    }
                }
                return;
            }

            var parts = [];
            resultSets.forEach(function (rs, idx) {
                parts.push('<div class="mb-3">');
                parts.push('<div class="small fw-bold text-secondary mb-1">Result Set ', (idx + 1), ' (', rs.totalRowsRead, ' rows', (rs.isTruncated ? ', truncated' : ''), ')</div>');
                parts.push('<div class="border rounded" style="max-height: 360px; overflow: auto; width: 100%;"><table class="table table-sm table-bordered table-striped table-hover small mb-0" style="width: max-content; min-width: 100%;">');
                parts.push('<thead class="table-light" style="position: sticky; top: 0; z-index: 2;"><tr>');
                var cols = rs.columns || [];
                for (var c = 0; c < cols.length; c++) {
                    parts.push('<th class="text-nowrap">', escapeHtml(cols[c]), '</th>');
                }
                parts.push('</tr></thead><tbody>');
                if (!rs.rows || rs.rows.length === 0) {
                    parts.push('<tr><td colspan="', Math.max(1, cols.length), '" class="text-center text-muted py-2">No rows returned (0 rows).</td></tr>');
                } else {
                    for (var r = 0; r < rs.rows.length; r++) {
                        var row = rs.rows[r];
                        parts.push('<tr>');
                        for (var k = 0; k < row.length; k++) {
                            var cell = row[k];
                            parts.push('<td class="text-nowrap">', (cell === null ? '<span class="text-muted fst-italic">NULL</span>' : escapeHtml(cell)), '</td>');
                        }
                        parts.push('</tr>');
                    }
                }
                parts.push('</tbody></table></div></div>');
            });
            $('#res-data-pane').html(parts.join(''));

            var dataTab = document.getElementById('res-data-tab');
            if (dataTab && window.bootstrap) {
                bootstrap.Tab.getOrCreateInstance(dataTab).show();
            }
        }

        function executeSqlCommand() {
            var sql = $('#sqlEditor').val();
            if (!sql || !sql.trim()) {
                toastr.warning('Please enter a SQL command.');
                return;
            }

            setStatus('Executing...', 'bg-warning text-dark');
            $('#btnExecuteSql').prop('disabled', true);

            $.ajax({
                url: '/SqlExecutor/ExecuteSql',
                type: 'POST',
                contentType: 'application/json',
                data: JSON.stringify({ sql: sql }),
                success: function (res) {
                    renderExecutionResponse(res);
                    if (res && res.isSuccess) {
                        setStatus('Success', 'bg-success text-white');
                        toastr.success('SQL executed successfully.');
                        loadDatabaseObjects();
                    } else {
                        setStatus('Failed', 'bg-danger text-white');
                        toastr.error((res && res.message) ? res.message : 'SQL execution failed.');
                    }
                },
                error: function (xhr) {
                    setStatus('Error', 'bg-danger text-white');
                    toastr.error(xhr.responseText || 'Failed to execute SQL.');
                },
                complete: function () {
                    $('#btnExecuteSql').prop('disabled', false);
                }
            });
        }

        function executeStoredProcedure() {
            var schema = $('#selectedProcSchema').val();
            var name = $('#selectedProcName').val();
            if (!schema || !name) {
                toastr.warning('Please select a Stored Procedure first.');
                return;
            }

            var params = [];
            $('#procParamsContainer .js-proc-param').each(function () {
                var $inp = $(this);
                var pName = $inp.data('name');
                var dType = $inp.data('type') || '';
                var isOut = String($inp.data('output')) === '1';
                var expectsEmpty = String($inp.data('expects-empty')) === '1';
                var isNull = $('#procParamsContainer input.js-proc-null[data-target="#' + $inp.attr('id') + '"]').is(':checked');
                var rawVal = $inp.val();
                var val = Array.isArray(rawVal) ? rawVal.join(',') : (rawVal != null ? String(rawVal) : '');

                // Empty input defaults to empty string if SP checks = '' (like GPAnalysedReport2), otherwise NULL
                if (!isNull && val === '' && !expectsEmpty) {
                    isNull = true;
                }

                params.push({
                    name: pName,
                    value: isNull ? null : val,
                    dataType: dType,
                    isNull: isNull,
                    isOutput: isOut
                });
            });

            setStatus('Running Procedure...', 'bg-warning text-dark');
            $('#btnRunProc').prop('disabled', true);

            $.ajax({
                url: '/SqlExecutor/ExecuteProcedure',
                type: 'POST',
                contentType: 'application/json',
                data: JSON.stringify({ schema: schema, name: name, parameters: params }),
                success: function (res) {
                    renderExecutionResponse(res);
                    if (res && res.isSuccess) {
                        setStatus('Success', 'bg-success text-white');
                        toastr.success('Procedure executed successfully.');
                    } else {
                        setStatus('Failed', 'bg-danger text-white');
                        toastr.error((res && res.message) ? res.message : 'Procedure execution failed.');
                    }
                },
                error: function (xhr) {
                    setStatus('Error', 'bg-danger text-white');
                    toastr.error(xhr.responseText || 'Failed to execute procedure.');
                },
                complete: function () {
                    $('#btnRunProc').prop('disabled', false);
                }
            });
        }

        function buildAddColumnSql() {
            if (!selectedTableContext) return '';
            var colName = ($('#addColName').val() || '').trim().replace(/[\[\]]/g, '');
            var colType = $('#addColType').val() || 'NVARCHAR(50)';
            var isNullable = $('#addColNullable').is(':checked');
            var defVal = ($('#addColDefault').val() || '').trim();
            var tbl = '[' + selectedTableContext.schema + '].[' + selectedTableContext.name + ']';
            var col = '[' + (colName || 'NewColumn') + ']';
            var sql = 'ALTER TABLE ' + tbl + ' ADD ' + col + ' ' + colType + (isNullable ? ' NULL' : ' NOT NULL');
            if (defVal) {
                sql += ' DEFAULT (' + defVal + ')';
            }
            sql += ';';
            return sql;
        }

        $('#btnAddTableColumn').on('click', function () {
            if (!selectedTableContext) {
                toastr.warning('Please select a Table first.');
                return;
            }
            $('#addColTableDisplay').val('[' + selectedTableContext.schema + '].[' + selectedTableContext.name + ']');
            $('#addColName').val('');
            $('#addColDefault').val('');
            $('#addColNullable').prop('checked', true);
            $('#addColSqlPreview').text(buildAddColumnSql());
            if (window.bootstrap) {
                bootstrap.Modal.getOrCreateInstance(document.getElementById('addColumnModal')).show();
            } else {
                $('#addColumnModal').modal('show');
            }
        });

        $('#addColName, #addColType, #addColDefault, #addColNullable').on('input change', function () {
            $('#addColSqlPreview').text(buildAddColumnSql());
        });

        $('#btnAddColToEditor').on('click', function () {
            var colName = ($('#addColName').val() || '').trim();
            if (!colName) {
                toastr.warning('Please enter a column name.');
                return;
            }
            $('#sqlEditor').val(buildAddColumnSql());
            lintSqlAndRenderUnderlines();
            if (window.bootstrap) {
                bootstrap.Modal.getOrCreateInstance(document.getElementById('addColumnModal')).hide();
            } else {
                $('#addColumnModal').modal('hide');
            }
        });

        $('#btnAddColExecute').on('click', function () {
            var colName = ($('#addColName').val() || '').trim();
            if (!colName) {
                toastr.warning('Please enter a column name.');
                return;
            }
            var sql = buildAddColumnSql();
            var $btn = $(this).prop('disabled', true);
            $.ajax({
                url: '/SqlExecutor/ExecuteSql',
                type: 'POST',
                contentType: 'application/json',
                data: JSON.stringify({ sql: sql }),
                success: function (res) {
                    renderExecutionResponse(res);
                    if (res && res.isSuccess) {
                        toastr.success('Column added successfully.');
                        if (window.bootstrap) {
                            bootstrap.Modal.getOrCreateInstance(document.getElementById('addColumnModal')).hide();
                        } else {
                            $('#addColumnModal').modal('hide');
                        }
                        if (selectedTableContext) {
                            loadObjectToEditor(selectedTableContext.schema, selectedTableContext.name, 'TABLE');
                        }
                    } else {
                        toastr.error((res && res.message) ? res.message : 'Failed to add column.');
                    }
                },
                error: function (xhr) {
                    toastr.error(xhr.responseText || 'Failed to add column.');
                },
                complete: function () {
                    $btn.prop('disabled', false);
                }
            });
        });

        $('#btnInsertTemplate').on('click', function () {
            if (!selectedTableContext) {
                toastr.warning('Please select a Table first.');
                return;
            }
            var cols = (selectedTableContext.columns || []).filter(function (c) { return !c.isIdentity; });
            if (cols.length === 0) {
                toastr.info('No insertable columns found.');
                return;
            }
            var colNames = cols.map(function (c) { return '[' + c.name + ']'; }).join(', ');
            var colPlaceholders = cols.map(function (c) {
                var dt = (c.dataType || '').toLowerCase();
                if (dt === 'bit') return '1';
                if (dt === 'int' || dt === 'bigint' || dt === 'smallint' || dt === 'tinyint' || dt === 'decimal' || dt === 'numeric' || dt === 'float' || dt === 'money') return '0';
                if (dt === 'date' || dt === 'datetime' || dt === 'datetime2' || dt === 'smalldatetime') return 'GETDATE()';
                return c.isNullable ? 'NULL' : "''";
            }).join(', ');
            var tbl = '[' + selectedTableContext.schema + '].[' + selectedTableContext.name + ']';
            var insertSql = 'INSERT INTO ' + tbl + ' (' + colNames + ')\nVALUES (' + colPlaceholders + ');';
            $('#sqlEditor').val(insertSql);
            lintSqlAndRenderUnderlines();
        });

        // Events
        $('#btnRefreshObjects').on('click', function () {
            loadDatabaseObjects();
            loadFilterLookups();
            loadScreensAndReports();
        });

        var currentIndexesList = [];

        function quoteSqlIdent(name) {
            return '[' + String(name || '').replace(/]/g, ']]') + ']';
        }

        function formatFullTableName(tableStr) {
            var parts = String(tableStr || '').split('.');
            if (parts.length >= 2) {
                return quoteSqlIdent(parts[0]) + '.' + quoteSqlIdent(parts.slice(1).join('.'));
            }
            return quoteSqlIdent(tableStr);
        }

        function buildIndexScript(ix, mode) {
            var fullTable = formatFullTableName(ix.table);
            var idxName = quoteSqlIdent(ix.indexName);
            var idxNameLiteral = String(ix.indexName || '').replace(/'/g, "''");
            var fullTableLiteral = fullTable.replace(/'/g, "''");
            var idxType = (ix.indexType || 'NONCLUSTERED').toUpperCase();
            if (idxType !== 'CLUSTERED' && idxType !== 'NONCLUSTERED') {
                idxType = 'NONCLUSTERED';
            }
            var fileGroup = quoteSqlIdent(ix.fileGroup || 'PRIMARY');
            var isConstraint = !!(ix.isPrimaryKey || ix.isUniqueConstraint);

            var keyCols = String(ix.keyColumns || '')
                .split(',')
                .map(function (c) { return c.trim(); })
                .filter(Boolean)
                .map(function (c) {
                    var isDesc = /\s+DESC$/i.test(c);
                    var colName = c.replace(/\s+(ASC|DESC)$/i, '').trim();
                    return '    ' + quoteSqlIdent(colName) + (isDesc ? ' DESC' : ' ASC');
                });

            var incCols = String(ix.includedColumns || '')
                .split(',')
                .map(function (c) { return c.trim(); })
                .filter(Boolean)
                .map(function (c) { return quoteSqlIdent(c); });

            var dropSql = '';
            if (isConstraint) {
                dropSql = 'IF EXISTS (SELECT 1 FROM sys.indexes WHERE name = N\'' + idxNameLiteral + '\' AND object_id = OBJECT_ID(N\'' + fullTableLiteral + '\'))\n' +
                    '    ALTER TABLE ' + fullTable + ' DROP CONSTRAINT ' + idxName + ';';
            } else {
                dropSql = 'DROP INDEX IF EXISTS ' + idxName + ' ON ' + fullTable + ';';
            }

            var createSql = '';
            if (ix.isPrimaryKey) {
                createSql = 'ALTER TABLE ' + fullTable + ' ADD CONSTRAINT ' + idxName + ' PRIMARY KEY ' + idxType + '\n(\n' +
                    keyCols.join(',\n') + '\n) ON ' + fileGroup + ';';
            } else if (ix.isUniqueConstraint) {
                createSql = 'ALTER TABLE ' + fullTable + ' ADD CONSTRAINT ' + idxName + ' UNIQUE ' + idxType + '\n(\n' +
                    keyCols.join(',\n') + '\n) ON ' + fileGroup + ';';
            } else {
                createSql = 'CREATE ' + (ix.isUnique ? 'UNIQUE ' : '') + idxType + ' INDEX ' + idxName + ' ON ' + fullTable + '\n(\n' +
                    keyCols.join(',\n') + '\n)';
                if (incCols.length > 0) {
                    createSql += '\nINCLUDE (' + incCols.join(', ') + ')';
                }
                if (ix.filterDefinition) {
                    createSql += '\nWHERE ' + ix.filterDefinition;
                }
                createSql += '\nON ' + fileGroup + ';';
            }

            if (mode === 'DROP') return dropSql;
            if (mode === 'CREATE') return createSql;
            return dropSql + '\nGO\n\n' + createSql;
        }

        function openIndexScriptModal(ix, mode) {
            var modeLabel = mode === 'CREATE' ? 'CREATE To' : (mode === 'DROP' ? 'DROP To' : 'DROP And CREATE To');
            var script = buildIndexScript(ix, mode);
            $('#indexScriptModalTitle').html('<i class="fas fa-bolt me-1 text-warning"></i> ' + escapeHtml(modeLabel) + ' — <span class="font-monospace">' + escapeHtml(ix.indexName) + '</span>');
            $('#indexScriptContent').val(script);
            if (window.bootstrap) {
                bootstrap.Modal.getOrCreateInstance(document.getElementById('indexScriptModal')).show();
            } else {
                $('#indexScriptModal').modal('show');
            }
        }

        function renderScreenIndexes(indexes) {
            var list = indexes || [];
            currentIndexesList = list;
            $('#indexesCountBadge').text(list.length);
            if (list.length === 0) {
                $('#screenIndexesBody').html('<div class="text-muted small p-1">No indexes found for the matched tables.</div>');
                $('#screenIndexesCard').removeClass('d-none');
                return;
            }

            var html = '<div class="table-responsive"><table class="table table-sm table-bordered table-striped table-hover small mb-0">' +
                '<thead class="table-light"><tr>' +
                '<th>Table</th><th>Index Name</th><th>Type</th><th>Key Columns</th><th>Included Columns</th><th class="text-center align-middle" style="width:110px;">View</th>' +
                '</tr></thead><tbody>';
            list.forEach(function (ix, idx) {
                var badges = escapeHtml(ix.indexType || '');
                if (ix.isPrimaryKey) badges += ' <span class="badge bg-primary-subtle text-primary">PK</span>';
                else if (ix.isUniqueConstraint) badges += ' <span class="badge bg-info-subtle text-dark">UQ</span>';
                else if (ix.isUnique) badges += ' <span class="badge bg-info-subtle text-dark">UNIQUE</span>';

                html += '<tr>' +
                    '<td class="font-monospace text-nowrap">' + escapeHtml(ix.table) + '</td>' +
                    '<td class="font-monospace text-nowrap fw-semibold">' + escapeHtml(ix.indexName) + '</td>' +
                    '<td class="text-nowrap">' + badges + '</td>' +
                    '<td class="font-monospace">' + escapeHtml(ix.keyColumns || '') + '</td>' +
                    '<td class="font-monospace text-muted">' + escapeHtml(ix.includedColumns || '-') + '</td>' +
                    '<td class="text-center align-middle text-nowrap">' +
                        '<div class="dropdown d-inline-block">' +
                            '<button class="btn btn-xs btn-outline-primary dropdown-toggle py-0 px-2" type="button" data-bs-toggle="dropdown" data-bs-popper-config=\'{"strategy":"fixed"}\' aria-expanded="false">' +
                                '<i class="fas fa-eye me-1"></i>View' +
                            '</button>' +
                            '<ul class="dropdown-menu dropdown-menu-end shadow-sm small">' +
                                '<li><a class="dropdown-item index-script-action" href="#" data-index="' + idx + '" data-mode="CREATE"><i class="fas fa-plus-circle text-success me-2"></i>CREATE To</a></li>' +
                                '<li><a class="dropdown-item index-script-action" href="#" data-index="' + idx + '" data-mode="DROP"><i class="fas fa-trash-alt text-danger me-2"></i>DROP To</a></li>' +
                                '<li><a class="dropdown-item index-script-action" href="#" data-index="' + idx + '" data-mode="DROP_CREATE"><i class="fas fa-sync-alt text-primary me-2"></i>DROP And CREATE To</a></li>' +
                            '</ul>' +
                        '</div>' +
                    '</td>' +
                    '</tr>';
            });
            html += '</tbody></table></div>';
            $('#screenIndexesBody').html(html);
            $('#screenIndexesCard').removeClass('d-none');
        }

        $(document).on('click', '.index-script-action', function (e) {
            e.preventDefault();
            var idx = parseInt($(this).attr('data-index'), 10);
            var mode = $(this).attr('data-mode') || 'CREATE';
            var ix = currentIndexesList[idx];
            if (ix) {
                openIndexScriptModal(ix, mode);
            }
        });

        $('#btnCopyIndexScript').on('click', function () {
            var text = $('#indexScriptContent').val() || '';
            if (navigator.clipboard && navigator.clipboard.writeText) {
                navigator.clipboard.writeText(text).then(function () {
                    toastr.success('Script copied to clipboard.');
                });
            }
        });

        $('#btnLoadIndexScriptToEditor').on('click', function () {
            var text = $('#indexScriptContent').val() || '';
            $('#sqlEditor').val(text);
            lintSqlAndRenderUnderlines();
            if (window.bootstrap) {
                bootstrap.Modal.getOrCreateInstance(document.getElementById('indexScriptModal')).hide();
            } else {
                $('#indexScriptModal').modal('hide');
            }
            toastr.info('Index script loaded to editor.');
        });

        $('#btnExecuteIndexScript').on('click', function () {
            var sql = ($('#indexScriptContent').val() || '').trim();
            if (!sql) {
                toastr.warning('Script is empty.');
                return;
            }
            var $btn = $(this).prop('disabled', true);
            $.ajax({
                url: '/SqlExecutor/ExecuteSql',
                type: 'POST',
                contentType: 'application/json',
                data: JSON.stringify({ sql: sql }),
                success: function (res) {
                    renderExecutionResponse(res);
                    if (res && res.isSuccess) {
                        toastr.success('Index script executed successfully.');
                        if (window.bootstrap) {
                            bootstrap.Modal.getOrCreateInstance(document.getElementById('indexScriptModal')).hide();
                        } else {
                            $('#indexScriptModal').modal('hide');
                        }
                        if (selectedTableContext) {
                            loadTableIndexes(selectedTableContext.schema, selectedTableContext.name);
                        }
                    } else {
                        toastr.error((res && res.message) ? res.message : 'Execution failed.');
                    }
                },
                error: function (xhr) {
                    toastr.error(xhr.responseText || 'Execution failed.');
                },
                complete: function () {
                    $btn.prop('disabled', false);
                }
            });
        });

        var isSyncingScreenReport = false;
        function handleScreenOrReportChange(raw, otherDropdownId) {
            if (isSyncingScreenReport) return;

            if (!raw) {
                if (!$('#' + otherDropdownId).val()) {
                    applyObjectSet(fullObjects);
                    $('#screenIndexesCard').addClass('d-none');
                }
                return;
            }

            if ($('#' + otherDropdownId).val()) {
                isSyncingScreenReport = true;
                if (typeof window.clearCustomDropdownById === 'function') {
                    window.clearCustomDropdownById(otherDropdownId);
                } else {
                    $('#' + otherDropdownId).val('');
                }
                isSyncingScreenReport = false;
            }

            var parts = String(raw).split('|');
            var ctrlName = parts[0] || '';
            var tblName = parts[1] || '';
            if (!ctrlName) {
                applyObjectSet(fullObjects);
                $('#screenIndexesCard').addClass('d-none');
                return;
            }

            setStatus('Filtering objects...', 'bg-warning text-dark');
            $('#screenIndexesCard').addClass('d-none');
            $.get('/SqlExecutor/GetScreenObjects', { controllerName: ctrlName, tableName: tblName }, function (res) {
                if (res && res.isSuccess) {
                    applyObjectSet(res);
                    if ((res.procedures || []).length > 0 && !$('#tab-procs').hasClass('active')) {
                        var pTab = document.getElementById('tab-procs');
                        if (pTab && window.bootstrap) bootstrap.Tab.getOrCreateInstance(pTab).show();
                    } else if ((res.procedures || []).length === 0 && (res.tables || []).length > 0 && !$('#tab-tables').hasClass('active')) {
                        var tTab = document.getElementById('tab-tables');
                        if (tTab && window.bootstrap) bootstrap.Tab.getOrCreateInstance(tTab).show();
                    }
                    setStatus('Ready', 'bg-light text-dark');
                } else {
                    setStatus('Error', 'bg-danger text-white');
                    toastr.error((res && res.message) ? res.message : 'Failed to load objects.');
                }
            });
        }

        $(document).on('change', '#screenFilterDropdown', function () {
            handleScreenOrReportChange($(this).val(), 'reportFilterDropdown');
        });

        $(document).on('change', '#reportFilterDropdown', function () {
            handleScreenOrReportChange($(this).val(), 'screenFilterDropdown');
        });

        $('#dbObjectTabs button[data-bs-toggle="tab"]').on('shown.bs.tab', function () {
            populateObjectDropdown(getActiveObjectType());
        });

        function clearExecutorOutputAndInputs() {
            selectedTableContext = null;
            $('#btnAddTableColumn, #btnInsertTemplate').addClass('d-none');
            $('#sqlEditor').val('');
            lintSqlAndRenderUnderlines();
            $('#uploadedSqlFileBadge').text('').addClass('d-none');
            $('#selectedProcSchema').val('');
            $('#selectedProcName').val('');
            $('#selectedProcDisplay').val('');
            $('#procParamsContainer').html('<div class="text-muted small">Select a stored procedure from the Database Explorer to load its parameters.</div>');
            $('#res-data-pane').html('<div class="text-muted small p-2">No results yet. Execute a query or stored procedure to see results.</div>');
            $('#execMessagesOutput').text('Ready.');
            $('#resultSetCountBadge').text('0');
            $('#execTimingSpan').text('');
            $('#screenIndexesCard').addClass('d-none');
            $('#screenIndexesBody').html('');
            $('#indexesCountBadge').text('0');
            setStatus('Ready', 'bg-light text-dark');
        }

        $(document).on('change', '#dbObjectDropdown', function () {
            var raw = $(this).val();
            if (!raw) {
                clearExecutorOutputAndInputs();
                return;
            }
            var parts = String(raw).split('|');
            if (parts.length === 3) {
                selectDatabaseObject(parts[1], parts[2], parts[0]);
            }
        });

        $('#btnLoadProcScript').on('click', function () {
            var schema = $('#selectedProcSchema').val();
            var name = $('#selectedProcName').val();
            if (!schema || !name) {
                toastr.info('Select a stored procedure first.');
                return;
            }
            loadObjectToEditor(schema, name, 'PROCEDURE');
        });

        $(document).on('change', '.js-proc-null', function () {
            var target = $(this).data('target');
            $(target).prop('disabled', $(this).is(':checked'));
        });

        $('#btnExecuteSql').on('click', executeSqlCommand);
        $('#btnRunProc').on('click', executeStoredProcedure);
        $('#btnClearSql').on('click', function () {
            $('#sqlEditor').val('');
            lintSqlAndRenderUnderlines();
            $('#uploadedSqlFileBadge').text('').addClass('d-none');
            $('#res-data-pane').html('<div class="text-muted small p-2">Cleared.</div>');
            $('#execMessagesOutput').text('Ready.');
            $('#resultSetCountBadge').text('0');
            $('#execTimingSpan').text('');
            setStatus('Ready', 'bg-light text-dark');
        });

        function loadFilesToEditor(files) {
            if (!files || files.length === 0) return;
            var fileArr = Array.prototype.slice.call(files);
            var contents = [];
            var loadedCount = 0;

            fileArr.forEach(function (file, idx) {
                var reader = new FileReader();
                reader.onload = function (ev) {
                    contents[idx] = '-- File: ' + file.name + '\n' + (ev.target.result || '');
                    loadedCount++;
                    if (loadedCount === fileArr.length) {
                        $('#sqlEditor').val(contents.join('\nGO\n\n'));
                        lintSqlAndRenderUnderlines();
                        var names = fileArr.map(function (f) { return f.name; }).join(', ');
                        $('#uploadedSqlFileBadge').text(names).removeClass('d-none');
                        toastr.info('Loaded into editor: ' + names);
                    }
                };
                reader.readAsText(file);
            });
        }

        $('#sqlFileInput').on('change', function (e) {
            loadFilesToEditor(e.target.files);
            $(this).val('');
        });

        $('#sqlEditor').on('dragover', function (e) {
            e.preventDefault();
            e.stopPropagation();
            $(this).addClass('border-primary');
        }).on('dragleave drop', function (e) {
            e.preventDefault();
            e.stopPropagation();
            $(this).removeClass('border-primary');
            if (e.type === 'drop' && e.originalEvent.dataTransfer && e.originalEvent.dataTransfer.files.length) {
                loadFilesToEditor(e.originalEvent.dataTransfer.files);
            }
        });

        var allTableColumnsMap = {};
        var allTableColumnsShortMap = {};

        function loadAllTableColumns() {
            $.get('/SqlExecutor/GetAllColumns', function (res) {
                if (res && res.isSuccess && res.columnsByTable) {
                    allTableColumnsMap = {};
                    allTableColumnsShortMap = {};
                    Object.keys(res.columnsByTable).forEach(function (k) {
                        var cols = res.columnsByTable[k] || [];
                        allTableColumnsMap[k.toLowerCase()] = { fullKey: k, columns: cols };
                        var dot = k.indexOf('.');
                        var shortName = (dot >= 0 ? k.substring(dot + 1) : k).toLowerCase();
                        if (!allTableColumnsShortMap[shortName]) {
                            allTableColumnsShortMap[shortName] = { fullKey: k, columns: cols };
                        }
                    });
                    lintSqlAndRenderUnderlines();
                }
            });
        }

        function resolveTableColumns(schema, tableName) {
            if (schema) {
                var full = (schema + '.' + tableName).toLowerCase();
                if (allTableColumnsMap[full]) return allTableColumnsMap[full];
            }
            var shortKey = (tableName || '').toLowerCase();
            return allTableColumnsShortMap[shortKey] || null;
        }

        function extractQueryTableRefs(text) {
            var refs = { tables: [], aliasMap: {}, allColumnsSet: {}, allColumnsList: [], tableNamesSet: {} };
            if (!text) return refs;

            // Strip comments and string literals with spaces of same length to preserve positions if needed
            var clean = text
                .replace(/--[^\n]*/g, ' ')
                .replace(/\/\*[\s\S]*?\*\//g, ' ')
                .replace(/'(?:''|[^'])*'/g, '\'\'');

            var re = /\b(FROM|JOIN|INTO|UPDATE)\s+(?:\[?([A-Za-z_][A-Za-z0-9_]*)\]?\s*\.\s*)?\[?([A-Za-z_][A-Za-z0-9_]*)\]?(?:\s+(?:AS\s+)?([A-Za-z_][A-Za-z0-9_]*))?/gi;
            var m;
            var addedTables = {};
            while ((m = re.exec(clean)) !== null) {
                var sch = m[2] || '';
                var tbl = m[3] || '';
                var alias = m[4] || '';
                var resolved = resolveTableColumns(sch, tbl);
                if (!resolved) continue;

                refs.tableNamesSet[tbl.toUpperCase()] = true;
                if (sch) refs.tableNamesSet[sch.toUpperCase()] = true;

                if (!addedTables[resolved.fullKey]) {
                    addedTables[resolved.fullKey] = true;
                    refs.tables.push({ fullKey: resolved.fullKey, columns: resolved.columns });
                    resolved.columns.forEach(function (c) {
                        var cu = c.toUpperCase();
                        if (!refs.allColumnsSet[cu]) {
                            refs.allColumnsSet[cu] = c;
                            refs.allColumnsList.push({ colName: c, table: resolved.fullKey });
                        }
                    });
                }

                if (alias && !VALID_SQL_SET[alias.toUpperCase()]) {
                    refs.aliasMap[alias.toUpperCase()] = { fullKey: resolved.fullKey, columns: resolved.columns };
                    refs.tableNamesSet[alias.toUpperCase()] = true;
                }
            }
            return refs;
        }

        function getPreviousKeywordBefore(text, pos) {
            var before = text.substring(0, pos).replace(/--[^\n]*$/gm, '');
            var m = before.match(/([A-Za-z_][A-Za-z0-9_]*)\s*$/);
            return m ? m[1].toUpperCase() : '';
        }

        function getSqlClauseAt(text, pos) {
            var before = text.substring(0, pos)
                .replace(/--[^\n]*/g, ' ')
                .replace(/\/\*[\s\S]*?\*\//g, ' ')
                .replace(/'(?:''|[^'])*'/g, '\'\'');
            var re = /\b(SELECT|FROM|JOIN|WHERE|ON|SET|GROUP\s+BY|ORDER\s+BY|HAVING|INTO|UPDATE|VALUES)\b/gi;
            var lastClause = '';
            var m;
            while ((m = re.exec(before)) !== null) {
                lastClause = m[1].toUpperCase().replace(/\s+/g, ' ');
            }
            return lastClause;
        }

        var sqlAcItems = [];
        var sqlAcActiveIdx = 0;
        var sqlAcToken = null;

        function hideSqlAutocomplete() {
            $('#sqlAutocompleteMenu').addClass('d-none').empty();
            sqlAcItems = [];
            sqlAcActiveIdx = 0;
            sqlAcToken = null;
        }

        function getEditorTokenAtCursor(textarea) {
            var pos = textarea.selectionStart || 0;
            var val = textarea.value || '';
            var start = pos;
            while (start > 0 && /[A-Za-z0-9_.\[\]]/.test(val.charAt(start - 1))) {
                start--;
            }
            var raw = val.substring(start, pos);
            var clean = raw.replace(/[\[\]]/g, '');
            var dotIdx = clean.lastIndexOf('.');
            var schemaPart = dotIdx >= 0 ? clean.substring(0, dotIdx) : '';
            var query = dotIdx >= 0 ? clean.substring(dotIdx + 1) : clean;
            var dotPos = raw.lastIndexOf('.');
            return {
                start: start,
                end: pos,
                raw: raw,
                schemaPart: schemaPart,
                query: query,
                dotOffset: dotPos >= 0 ? start + dotPos + 1 : -1
            };
        }

        function getTextareaCaretCoords(textarea, pos) {
            var style = window.getComputedStyle(textarea);
            var mirror = document.createElement('div');
            var props = [
                'boxSizing', 'width', 'fontFamily', 'fontSize', 'fontWeight', 'fontStyle',
                'letterSpacing', 'textTransform', 'wordSpacing', 'textIndent',
                'paddingTop', 'paddingRight', 'paddingBottom', 'paddingLeft',
                'borderTopWidth', 'borderRightWidth', 'borderBottomWidth', 'borderLeftWidth',
                'lineHeight'
            ];
            mirror.style.position = 'absolute';
            mirror.style.visibility = 'hidden';
            mirror.style.whiteSpace = 'pre-wrap';
            mirror.style.wordWrap = 'break-word';
            mirror.style.overflow = 'hidden';
            props.forEach(function (p) {
                mirror.style[p] = style[p];
            });
            mirror.textContent = (textarea.value || '').substring(0, pos);
            var span = document.createElement('span');
            span.textContent = (textarea.value || '').substring(pos) || '.';
            mirror.appendChild(span);
            document.body.appendChild(mirror);
            var lineH = parseFloat(style.lineHeight) || 18;
            var top = span.offsetTop - textarea.scrollTop + lineH + 4;
            var left = span.offsetLeft - textarea.scrollLeft;
            document.body.removeChild(mirror);
            return { top: top, left: left };
        }

        function findMatchingDbObjects(schemaPart, query, minLen) {
            var q = (query || '').toLowerCase();
            var sp = (schemaPart || '').toLowerCase();
            if (q.length < (minLen || 1)) return [];

            var groups = [
                { list: fullObjects.tables || [], kind: 'TABLE', badge: 'bg-primary-subtle text-primary' },
                { list: fullObjects.views || [], kind: 'VIEW', badge: 'bg-info-subtle text-dark' }
            ];

            var prefixMatches = [];
            var containsMatches = [];

            groups.forEach(function (g) {
                g.list.forEach(function (item) {
                    if (sp && (item.schema || '').toLowerCase() !== sp) return;
                    var nameLower = (item.name || '').toLowerCase();
                    var idx = nameLower.indexOf(q);
                    if (idx === 0) {
                        prefixMatches.push({ schema: item.schema, name: item.name, kind: g.kind, badge: g.badge, isColumn: false });
                    } else if (idx > 0) {
                        containsMatches.push({ schema: item.schema, name: item.name, kind: g.kind, badge: g.badge, isColumn: false });
                    }
                });
            });

            return prefixMatches.concat(containsMatches).slice(0, 15);
        }

        function findMatchingColumns(colsList, query, minLen) {
            var q = (query || '').toLowerCase();
            if (q.length < (minLen || 1)) return [];
            var prefix = [];
            var contains = [];
            colsList.forEach(function (c) {
                var colName = typeof c === 'string' ? c : c.colName;
                var tableName = typeof c === 'string' ? '' : c.table;
                var low = colName.toLowerCase();
                var idx = low.indexOf(q);
                if (idx === 0) {
                    prefix.push({ name: colName, table: tableName, kind: 'COL', badge: 'bg-secondary-subtle text-dark', isColumn: true });
                } else if (idx > 0) {
                    contains.push({ name: colName, table: tableName, kind: 'COL', badge: 'bg-secondary-subtle text-dark', isColumn: true });
                }
            });
            return prefix.concat(contains).slice(0, 15);
        }

        function renderSqlAutocompleteMenu() {
            var $menu = $('#sqlAutocompleteMenu');
            if (!sqlAcItems.length) {
                hideSqlAutocomplete();
                return;
            }
            var html = '';
            sqlAcItems.forEach(function (item, idx) {
                var isAct = idx === sqlAcActiveIdx;
                var activeStyle = isAct ? ' style="background-color:#e8f2ff; color:#0a58ca; border-color:#cfe2ff;"' : '';
                var activeCls = isAct ? ' fw-semibold sql-ac-active' : '';
                var displayLabel = item.isColumn
                    ? (item.name + (item.table ? '  (' + item.table + ')' : ''))
                    : (item.schema + '.' + item.name);
                html += '<button type="button" class="list-group-item list-group-item-action py-1 px-2 d-flex justify-content-between align-items-center sql-ac-item' + activeCls + '" data-ac-idx="' + idx + '"' + activeStyle + '>' +
                    '<span class="font-monospace text-truncate me-2">' + escapeHtml(displayLabel) + '</span>' +
                    '<span class="badge ' + item.badge + '" style="font-size:0.68rem;">' + item.kind + '</span>' +
                    '</button>';
            });
            $menu.html(html).removeClass('d-none');
            var activeEl = $menu.find('.sql-ac-active')[0];
            if (activeEl && activeEl.scrollIntoView) {
                activeEl.scrollIntoView({ block: 'nearest' });
            }
        }

        function applySqlAutocomplete(idx) {
            var item = sqlAcItems[idx];
            var ta = document.getElementById('sqlEditor');
            if (!item || !ta || !sqlAcToken) {
                hideSqlAutocomplete();
                return;
            }
            recordSqlHistory(ta);
            var val = ta.value || '';
            var replaceStart = sqlAcToken.start;
            var insertText = '';
            if (item.isColumn) {
                insertText = item.name;
                if (sqlAcToken.dotOffset >= 0) {
                    replaceStart = sqlAcToken.dotOffset;
                }
            } else {
                insertText = (item.schema && item.schema.toLowerCase() !== 'dbo')
                    ? (item.schema + '.' + item.name)
                    : item.name;
            }
            ta.value = val.substring(0, replaceStart) + insertText + val.substring(sqlAcToken.end);
            var newPos = replaceStart + insertText.length;
            ta.selectionStart = ta.selectionEnd = newPos;
            ta.focus();
            recordSqlHistory(ta);
            hideSqlAutocomplete();
            lintSqlAndRenderUnderlines();
        }

        function updateSqlAutocomplete() {
            var ta = document.getElementById('sqlEditor');
            if (!ta) return;
            var text = ta.value || '';
            var token = getEditorTokenAtCursor(ta);
            if (!token) {
                hideSqlAutocomplete();
                return;
            }

            var prevKw = getPreviousKeywordBefore(text, token.start);
            var isTableContext = (prevKw === 'FROM' || prevKw === 'JOIN' || prevKw === 'INTO' || prevKw === 'UPDATE' || prevKw === 'APPLY');
            var matches = [];

            if (isTableContext) {
                // Only suggest tables AFTER FROM / JOIN / etc. when at least 2 chars of table name are typed
                if (token.query.length >= 2) {
                    matches = findMatchingDbObjects(token.schemaPart, token.query, 2);
                }
            } else {
                var tableRefs = extractQueryTableRefs(text);
                if (token.schemaPart) {
                    var aliasInfo = tableRefs.aliasMap[token.schemaPart.toUpperCase()];
                    if (aliasInfo && token.query.length >= 2) {
                        matches = findMatchingColumns(aliasInfo.columns, token.query, 2);
                    }
                } else if (token.query.length >= 2 && tableRefs.tables.length > 0) {
                    var clause = getSqlClauseAt(text, token.start);
                    if (clause === 'SELECT' || clause === 'WHERE' || clause === 'ON' || clause === 'SET' || clause === 'GROUP BY' || clause === 'ORDER BY' || clause === 'HAVING') {
                        matches = findMatchingColumns(tableRefs.allColumnsList, token.query, 2);
                    }
                }
            }

            if (!matches.length) {
                hideSqlAutocomplete();
                return;
            }
            sqlAcToken = token;
            sqlAcItems = matches;
            sqlAcActiveIdx = 0;

            var coords = getTextareaCaretCoords(ta, ta.selectionStart || 0);
            var maxLeft = Math.max(0, ta.clientWidth - 320);
            var left = Math.min(Math.max(0, coords.left), maxLeft);
            var top = Math.min(Math.max(24, coords.top), ta.clientHeight);
            $('#sqlAutocompleteMenu').css({ top: top + 'px', left: left + 'px' });
            renderSqlAutocompleteMenu();
        }

        var CORE_SQL_KEYWORDS = [
            'SELECT', 'FROM', 'WHERE', 'JOIN', 'INNER', 'LEFT', 'RIGHT', 'OUTER', 'FULL', 'CROSS', 'APPLY',
            'ON', 'AND', 'OR', 'NOT', 'IN', 'IS', 'NULL', 'AS', 'DISTINCT', 'TOP', 'GROUP', 'BY', 'HAVING',
            'ORDER', 'ASC', 'DESC', 'INSERT', 'INTO', 'VALUES', 'UPDATE', 'SET', 'DELETE', 'MERGE',
            'CREATE', 'ALTER', 'DROP', 'TABLE', 'VIEW', 'PROCEDURE', 'PROC', 'FUNCTION', 'INDEX', 'CLUSTERED',
            'NONCLUSTERED', 'CONSTRAINT', 'PRIMARY', 'KEY', 'FOREIGN', 'REFERENCES', 'UNIQUE', 'DEFAULT',
            'DECLARE', 'BEGIN', 'END', 'IF', 'ELSE', 'WHILE', 'RETURN', 'EXEC', 'EXECUTE', 'TRY', 'CATCH',
            'THROW', 'RAISERROR', 'TRANSACTION', 'COMMIT', 'ROLLBACK', 'UNION', 'ALL', 'EXCEPT', 'INTERSECT',
            'CASE', 'WHEN', 'THEN', 'EXISTS', 'BETWEEN', 'LIKE', 'WITH', 'NOLOCK', 'RECOMPILE', 'OPTION',
            'CAST', 'CONVERT', 'ISNULL', 'COALESCE', 'COUNT', 'SUM', 'AVG', 'MIN', 'MAX', 'ROW_NUMBER',
            'OVER', 'PARTITION', 'GO', 'USE', 'PRINT', 'NOCOUNT', 'ANSI_NULLS', 'QUOTED_IDENTIFIER'
        ];

        var EXTRA_SQL_WORDS = [
            'INT', 'BIGINT', 'SMALLINT', 'TINYINT', 'BIT', 'DECIMAL', 'NUMERIC', 'FLOAT', 'MONEY',
            'VARCHAR', 'NVARCHAR', 'CHAR', 'NCHAR', 'TEXT', 'DATE', 'DATETIME', 'DATETIME2', 'SMALLDATETIME',
            'TIME', 'UNIQUEIDENTIFIER', 'IDENTITY', 'OUTPUT', 'OUT', 'READONLY', 'CURSOR', 'FETCH', 'NEXT',
            'OPEN', 'CLOSE', 'DEALLOCATE', 'TRUNCATE', 'CHECK', 'TRIGGER', 'AFTER', 'INSTEAD', 'OF',
            'GETDATE', 'GETUTCDATE', 'SYSDATETIME', 'DATEADD', 'DATEDIFF', 'DATEPART', 'YEAR', 'MONTH', 'DAY',
            'LEN', 'SUBSTRING', 'LTRIM', 'RTRIM', 'TRIM', 'UPPER', 'LOWER', 'REPLACE', 'CHARINDEX', 'STUFF',
            'STRING_AGG', 'STRING_SPLIT', 'OBJECT_ID', 'SCOPE_IDENTITY', 'ERROR_MESSAGE', 'ERROR_NUMBER',
            'ASC', 'DESC', 'ONLY', 'OFFSET', 'ROWS', 'PERCENT', 'TIES', 'PIVOT', 'UNPIVOT', 'SCHEMABINDING'
        ];

        var VALID_SQL_SET = (function () {
            var map = {};
            CORE_SQL_KEYWORDS.concat(EXTRA_SQL_WORDS).forEach(function (w) { map[w] = true; });
            return map;
        })();

        function levenshteinDist(a, b) {
            var m = a.length, n = b.length;
            var dp = [];
            for (var i = 0; i <= m; i++) {
                dp[i] = [i];
            }
            for (var j = 0; j <= n; j++) {
                dp[0][j] = j;
            }
            for (var i = 1; i <= m; i++) {
                for (var j = 1; j <= n; j++) {
                    var cost = a.charAt(i - 1) === b.charAt(j - 1) ? 0 : 1;
                    dp[i][j] = Math.min(
                        dp[i - 1][j] + 1,
                        dp[i][j - 1] + 1,
                        dp[i - 1][j - 1] + cost
                    );
                }
            }
            return dp[m][n];
        }

        function findClosestSqlKeyword(word) {
            var up = word.toUpperCase();
            if (up.length < 3 || VALID_SQL_SET[up]) return null;
            var best = null;
            var bestDist = 99;
            for (var i = 0; i < CORE_SQL_KEYWORDS.length; i++) {
                var kw = CORE_SQL_KEYWORDS[i];
                if (Math.abs(kw.length - up.length) > 2) continue;
                var d = levenshteinDist(up, kw);
                var maxAllowed = up.length >= 6 ? 2 : 1;
                if (d <= maxAllowed && d < bestDist) {
                    bestDist = d;
                    best = kw;
                }
            }
            return best;
        }

        function syncEditorBackdropScroll() {
            var ta = document.getElementById('sqlEditor');
            var bd = document.getElementById('sqlEditorBackdrop');
            if (ta && bd) {
                bd.scrollTop = ta.scrollTop;
                bd.scrollLeft = ta.scrollLeft;
            }
        }

        function findClosestColumn(word, colsList) {
            var up = (word || '').toUpperCase();
            if (up.length < 4 || !colsList || !colsList.length) return null;
            var best = null;
            var bestDist = 99;
            var maxAllowed = up.length >= 10 ? 3 : (up.length >= 6 ? 2 : 1);
            for (var i = 0; i < colsList.length; i++) {
                var col = typeof colsList[i] === 'string' ? colsList[i] : colsList[i].colName;
                if (Math.abs(col.length - up.length) > maxAllowed) continue;
                var d = levenshteinDist(up, col.toUpperCase());
                if (d > 0 && d <= maxAllowed && d < bestDist) {
                    bestDist = d;
                    best = col;
                }
            }
            return best;
        }

        function lintSqlAndRenderUnderlines() {
            var ta = document.getElementById('sqlEditor');
            var bd = document.getElementById('sqlEditorBackdrop');
            if (!ta || !bd) return;

            var text = ta.value || '';
            recordSqlHistory(ta);
            if (!text) {
                bd.innerHTML = '';
                $('#sqlLintHint').addClass('d-none').empty();
                return;
            }

            var knownDbNames = {};
            [fullObjects.tables, fullObjects.views, fullObjects.procedures, fullObjects.functions].forEach(function (arr) {
                (arr || []).forEach(function (o) {
                    if (o.name) knownDbNames[o.name.toUpperCase()] = true;
                    if (o.schema) knownDbNames[o.schema.toUpperCase()] = true;
                });
            });

            var tableRefs = extractQueryTableRefs(text);
            var errors = [];
            var issues = [];
            var len = text.length;
            var i = 0;

            while (i < len) {
                var ch = text.charAt(i);
                var next = i + 1 < len ? text.charAt(i + 1) : '';

                // Line comment --
                if (ch === '-' && next === '-') {
                    var nl = text.indexOf('\n', i);
                    i = nl === -1 ? len : nl + 1;
                    continue;
                }
                // Block comment /* ... */
                if (ch === '/' && next === '*') {
                    var endC = text.indexOf('*/', i + 2);
                    if (endC === -1) {
                        errors.push({ start: i, end: len, msg: 'Unclosed block comment /*' });
                        issues.push('Unclosed comment /* ... */');
                        break;
                    }
                    i = endC + 2;
                    continue;
                }
                // String literal '...'
                if (ch === '\'') {
                    var j = i + 1;
                    var closed = false;
                    while (j < len) {
                        if (text.charAt(j) === '\'') {
                            if (j + 1 < len && text.charAt(j + 1) === '\'') {
                                j += 2;
                                continue;
                            }
                            closed = true;
                            j++;
                            break;
                        }
                        j++;
                    }
                    if (!closed) {
                        errors.push({ start: i, end: len, msg: 'Unclosed string literal' });
                        issues.push('Unclosed string literal (\')');
                        break;
                    }
                    i = j;
                    continue;
                }
                // Bracketed identifier [...]
                if (ch === '[') {
                    var endB = text.indexOf(']', i + 1);
                    if (endB === -1) {
                        errors.push({ start: i, end: len, msg: 'Unclosed bracket [' });
                        issues.push('Unclosed bracket [');
                        break;
                    }
                    i = endB + 1;
                    continue;
                }
                // Identifier / Word
                if (/[A-Za-z_@#]/.test(ch)) {
                    var start = i;
                    while (i < len && /[A-Za-z0-9_@#$]/.test(text.charAt(i))) {
                        i++;
                    }
                    var word = text.substring(start, i);
                    if (word.charAt(0) === '@' || word.charAt(0) === '#' || word.length < 3) {
                        continue;
                    }
                    var prevChar = start > 0 ? text.charAt(start - 1) : '';
                    var nextChar = i < len ? text.charAt(i) : '';
                    var up = word.toUpperCase();

                    // Check alias.columnName
                    if (prevChar === '.') {
                        var beforeDot = text.substring(0, start - 1);
                        var aliasMatch = beforeDot.match(/([A-Za-z_][A-Za-z0-9_]*)$/);
                        if (aliasMatch) {
                            var aliasKey = aliasMatch[1].toUpperCase();
                            var aliasInfo = tableRefs.aliasMap[aliasKey];
                            if (aliasInfo) {
                                var colFound = aliasInfo.columns.some(function (c) { return c.toUpperCase() === up; });
                                if (!colFound) {
                                    var colSug = findClosestColumn(word, aliasInfo.columns);
                                    var cMsg = colSug
                                        ? ('"' + word + '" → Did you mean "' + colSug + '"?')
                                        : ('Unknown column "' + word + '" on ' + aliasInfo.fullKey);
                                    errors.push({ start: start, end: i, msg: cMsg });
                                    if (issues.length < 4 && issues.indexOf(cMsg) === -1) issues.push(cMsg);
                                }
                            }
                        }
                        continue;
                    }

                    if (nextChar === '.' || VALID_SQL_SET[up] || knownDbNames[up] || tableRefs.tableNamesSet[up]) {
                        continue;
                    }

                    // Skip alias definitions right after AS
                    var prevKw = getPreviousKeywordBefore(text, start);
                    if (prevKw === 'AS') {
                        continue;
                    }

                    // Check column name typo in column clauses when query tables are known
                    var clause = getSqlClauseAt(text, start);
                    if (tableRefs.tables.length > 0 && (clause === 'SELECT' || clause === 'WHERE' || clause === 'ON' || clause === 'SET' || clause === 'GROUP BY' || clause === 'ORDER BY' || clause === 'HAVING')) {
                        if (tableRefs.allColumnsSet[up]) {
                            continue;
                        }
                        var colMatchSug = findClosestColumn(word, tableRefs.allColumnsList);
                        if (colMatchSug) {
                            var cm = '"' + word + '" → Did you mean "' + colMatchSug + '"?';
                            errors.push({ start: start, end: i, msg: cm });
                            if (issues.length < 4 && issues.indexOf(cm) === -1) issues.push(cm);
                            continue;
                        }
                    }

                    // Check SQL keyword typo (distance 1 for uppercase or any keyword-like typo such as JOEN / Joen)
                    var suggestion = findClosestSqlKeyword(word);
                    if (suggestion && (word === word.toUpperCase() || levenshteinDist(up, suggestion) === 1)) {
                        var msg = '"' + word + '" → Did you mean "' + suggestion + '"?';
                        errors.push({ start: start, end: i, msg: msg });
                        if (issues.length < 4 && issues.indexOf(msg) === -1) {
                            issues.push(msg);
                        }
                    }
                    continue;
                }
                i++;
            }

            if (errors.length === 0) {
                bd.textContent = text;
                $('#sqlLintHint').addClass('d-none').empty();
            } else {
                var outHtml = '';
                var cursor = 0;
                errors.forEach(function (err) {
                    if (err.start > cursor) {
                        outHtml += escapeHtml(text.substring(cursor, err.start));
                    }
                    outHtml += '<span class="sql-err-underline">' + escapeHtml(text.substring(err.start, err.end)) + '</span>';
                    cursor = err.end;
                });
                if (cursor < text.length) {
                    outHtml += escapeHtml(text.substring(cursor));
                }
                if (text.charAt(text.length - 1) === '\n') {
                    outHtml += ' ';
                }
                bd.innerHTML = outHtml;
                $('#sqlLintHint')
                    .html('<i class="fas fa-exclamation-triangle me-1"></i>' + escapeHtml(issues.join('  |  ')))
                    .removeClass('d-none');
            }
            syncEditorBackdropScroll();
        }

        var sqlUndoStack = [{ value: '', start: 0, end: 0 }];
        var sqlRedoStack = [];
        var isApplyingUndoRedo = false;

        function recordSqlHistory(ta) {
            if (isApplyingUndoRedo || !ta) return;
            var val = ta.value || '';
            var start = ta.selectionStart || 0;
            var end = ta.selectionEnd || 0;
            var top = sqlUndoStack.length ? sqlUndoStack[sqlUndoStack.length - 1] : null;
            if (top && top.value === val) return;
            sqlUndoStack.push({ value: val, start: start, end: end });
            if (sqlUndoStack.length > 200) {
                sqlUndoStack.shift();
            }
            sqlRedoStack = [];
        }

        function undoSqlEditor() {
            var ta = document.getElementById('sqlEditor');
            if (!ta || sqlUndoStack.length <= 1) return;
            isApplyingUndoRedo = true;
            var current = sqlUndoStack.pop();
            sqlRedoStack.push(current);
            var prev = sqlUndoStack[sqlUndoStack.length - 1];
            ta.value = prev.value;
            ta.selectionStart = prev.start;
            ta.selectionEnd = prev.end;
            isApplyingUndoRedo = false;
            hideSqlAutocomplete();
            lintSqlAndRenderUnderlines();
        }

        function redoSqlEditor() {
            var ta = document.getElementById('sqlEditor');
            if (!ta || sqlRedoStack.length === 0) return;
            isApplyingUndoRedo = true;
            var next = sqlRedoStack.pop();
            sqlUndoStack.push(next);
            ta.value = next.value;
            ta.selectionStart = next.start;
            ta.selectionEnd = next.end;
            isApplyingUndoRedo = false;
            hideSqlAutocomplete();
            lintSqlAndRenderUnderlines();
        }

        $('#sqlEditor').on('input', function () {
            recordSqlHistory(this);
            lintSqlAndRenderUnderlines();
            updateSqlAutocomplete();
        }).on('scroll', function () {
            syncEditorBackdropScroll();
        }).on('blur', function () {
            setTimeout(hideSqlAutocomplete, 150);
        });

        $(document).on('mousedown', '.sql-ac-item', function (e) {
            e.preventDefault();
            var idx = parseInt($(this).attr('data-ac-idx'), 10);
            applySqlAutocomplete(idx);
        });

        $('#sqlEditor').on('keydown', function (e) {
            if ((e.ctrlKey || e.metaKey) && !e.altKey) {
                var k = (e.key || '').toLowerCase();
                if (k === 'z' && !e.shiftKey) {
                    e.preventDefault();
                    undoSqlEditor();
                    return;
                }
                if (k === 'y' || (k === 'z' && e.shiftKey)) {
                    e.preventDefault();
                    redoSqlEditor();
                    return;
                }
            }

            var menuVisible = !$('#sqlAutocompleteMenu').hasClass('d-none') && sqlAcItems.length > 0;
            if (menuVisible) {
                if (e.key === 'ArrowDown') {
                    e.preventDefault();
                    sqlAcActiveIdx = (sqlAcActiveIdx + 1) % sqlAcItems.length;
                    renderSqlAutocompleteMenu();
                    return;
                }
                if (e.key === 'ArrowUp') {
                    e.preventDefault();
                    sqlAcActiveIdx = (sqlAcActiveIdx - 1 + sqlAcItems.length) % sqlAcItems.length;
                    renderSqlAutocompleteMenu();
                    return;
                }
                if (e.key === 'Enter' && !e.ctrlKey) {
                    e.preventDefault();
                    applySqlAutocomplete(sqlAcActiveIdx);
                    return;
                }
                if (e.key === 'Tab') {
                    e.preventDefault();
                    applySqlAutocomplete(sqlAcActiveIdx);
                    return;
                }
                if (e.key === 'Escape') {
                    e.preventDefault();
                    hideSqlAutocomplete();
                    return;
                }
            }

            if (e.ctrlKey && e.key === 'Enter') {
                e.preventDefault();
                hideSqlAutocomplete();
                executeSqlCommand();
            } else if (e.key === 'Tab') {
                e.preventDefault();
                recordSqlHistory(this);
                var start = this.selectionStart;
                var end = this.selectionEnd;
                var val = $(this).val();
                $(this).val(val.substring(0, start) + '    ' + val.substring(end));
                this.selectionStart = this.selectionEnd = start + 4;
                recordSqlHistory(this);
                lintSqlAndRenderUnderlines();
            }
        });

        // Initial load
        loadFilterLookups();
        loadDatabaseObjects();
        loadAllTableColumns();
        loadScreensAndReports();
    });
})(jQuery);
