/* Operational Fund Requisition Approval and Adjust Approval.
   One script for both screens; #ofrScreen tells it which one it is.
   Validation, journal and narration come from usp_OFR_ApproveAndPost, so the preview
   always matches what is posted. */
(function ($) {
    'use strict';

    const $screen = $('#ofrScreen');
    if (!$screen.length) return;

    const ctrl = '/' + $screen.data('controller');
    const isAdjust = $screen.data('mode') === 'adjust';
    const urls = {
        load: ctrl + '/LoadJob', preview: ctrl + '/PreviewJournal', approve: ctrl + '/Approve',
        cancel: ctrl + '/CancelApproval', exportReport: ctrl + '/ExportReport', journal: ctrl + '/JournalView', report: ctrl + '/VoucherReport'
    };

    let job = null;            // { header, lines, accounts }
    let editingOfrNo = '';
    let pendingTable = null, approvedTable = null;
    let previewTimer = null, previewXhr = null, loadSeq = 0, saving = false;

    //#region Helpers
    const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
    const breakable = s => esc(s).replace(/([\/_])/g, '$1<wbr>');      // long numbers wrap after / or _, never inside a number
    const cents = v => { const n = parseFloat(v); return isNaN(n) ? NaN : Math.round(n * 100); };
    const money = v => (Number(v) || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
    const dash = v => Number(v) ? money(v) : '-';          // hyphen in place of 0.00
    const moneyC = c => money((c || 0) / 100);
    const date = v => { if (!v) return ''; const d = new Date(v); return isNaN(d) ? '' : d.toLocaleDateString('en-GB'); };
    const today = () => new Date().toLocaleDateString('en-GB');

    function failMessage(xhr) {
        return (xhr && xhr.responseJSON && xhr.responseJSON.message) || 'The server did not respond. Check your connection and try again.';
    }
    function filterValue(sel) {
        const $el = $(sel), inst = $el.data('customDdInstance');
        const v = inst && inst.selected !== undefined && inst.selected !== null ? inst.selected : $el.val();
        return Array.isArray(v) ? v.filter(Boolean).join(',') : String(v || '').trim();
    }
    /* column titles for the card layout on small screens */
    function labelCells(table) {
        $(table).find('tbody a.js-edit').each(function () { $(this).addClass('ofr-id').html(breakable($(this).text())); });
        const titles = $(table).find('thead th').map((i, th) => $(th).text().trim()).get();
        $(table).find('tbody tr').each(function () {
            $(this).children('td:not([colspan])').each((i, td) => { td.setAttribute('data-label', titles[i] || ''); });
        });
    }
    //#endregion

    //#region Filters
    function fillList(url, selector, first, method) {
        $.ajax({ url: url, type: method || 'GET' }).done(function (rows) {
            const $s = $(selector).empty();
            if (first) $s.append(new Option(first, ''));
            (rows || []).forEach(r => $s.append(new Option(r.text ?? r.name ?? r, r.value ?? r.code ?? r.id ?? r)));
            if (window.reinitCustomDropdownById) window.reinitCustomDropdownById($s.attr('id'));
        });
    }
    function applyRange(range) {
        const to = new Date(), from = new Date();
        if (range === 'all') { $('#ofrFrom, #ofrTo').val(''); return; }
        if (range === '7d') from.setDate(from.getDate() - 7);
        else if (range === '30d') from.setDate(from.getDate() - 30);
        else if (range === 'month') from.setDate(1);
        else if (range === 'year') from.setMonth(0, 1);
        else if (range === '3m') from.setMonth(from.getMonth() - 3);
        $('#ofrFrom').val(from.toLocaleDateString('en-GB'));
        $('#ofrTo').val(to.toLocaleDateString('en-GB'));
    }
    const reloadPending = () => pendingTable && pendingTable.ajax.reload();
    //#endregion

    //#region Grids
    const textCell = v => `<span title="${esc(v)}">${esc(v)}</span>`;
    window.gctlRenderers = window.gctlRenderers || {};
    Object.assign(window.gctlRenderers, {
        ofrText: textCell,
        ofrFull: v => `<span class="ofr-full">${esc(v)}</span>`,
        ofrDate: date,
        ofrId: v => `<span class="ofr-id" title="${esc(v)}">${breakable(v)}</span>`,
        /* voucher number, status and the two views in one cell */
        ofrVoucher: (v, t, row) => v
            ? `<span class="ofr-v"><span class="ofr-v-no" title="Tk. ${money(row.voucherAmount)}">${esc(v)}</span><span class="ofr-chip ${row.voucherStatus === 'Approved' ? 'ok' : 'wait'}">${esc(row.voucherStatus)}</span>` +
              `<span class="ofr-v-act"><button type="button" class="ofr-act js-jv" data-ofr="${esc(row.ofrNo)}" title="View the journal voucher">JV</button>` +
              `<button type="button" class="ofr-act js-report" data-ofr="${esc(row.ofrNo)}" title="Open the Voucher Report">Voucher</button></span></span>`
            : `<span class="ofr-v"><span class="ofr-chip">No voucher</span><button type="button" class="ofr-act js-post" data-ofr="${esc(row.ofrNo)}" title="Open this requisition and save it to post the voucher">Post</button></span>`
    });

    const gridText = empty => ({ searchDelay: 450, language: { emptyTable: empty, zeroRecords: 'No job matches this search.' } });
    function startGrids() {
        pendingTable = $.gctlGrid.initFromModel({
            gridId: 'ofrPending',
            extraOptions: gridText(isAdjust ? 'No adjustment is waiting for approval in this period.' : 'No requisition is waiting for approval in this period.'),
            ajaxData: function (d) {
                d.customerId = filterValue('#ofrCustomer');
                d.shipmentModeId = filterValue('#ofrMode');
                d.branch = filterValue('#ofrBranch');
                d.port = filterValue('#ofrPort');
                d.jobStatus = filterValue('#ofrStatus');
                d.dateFrom = $('#ofrFrom').val();
                d.dateTo = $('#ofrTo').val();
                d.editOfrNo = editingOfrNo;
                delete d.columns;                     // not used by the server
            }
        });
        approvedTable = $.gctlGrid.initFromModel({
            gridId: 'ofrApproved',
            extraOptions: gridText('Nothing is approved yet.'),
            ajaxData: d => { delete d.columns; }
        });

        $('#ofrPending').on('draw.dt', function () {
            labelCells(this);
            if (job) $(this).find('input[type=radio]').filter((i, r) => r.value === job.header.jobNo)
                .prop('checked', true).closest('tr').addClass('selected-row');
        });
        $('#ofrApproved').on('draw.dt', function () {
            labelCells(this);
            $(this).find('tbody input[type=checkbox]').each(function () { this.checked = picked.has(this.value); $(this).closest('tr').toggleClass('selected-row', this.checked); });
            updateSelected();
        });
    }

    /* ticked OFR numbers; they stay ticked when the page, search or sorting changes */
    const picked = new Set();
    const selectedOfrs = () => picked.size ? [...picked] : editingOfrNo ? [editingOfrNo] : [];
    function updateSelected() {
        const $boxes = $('#ofrApproved tbody input[type=checkbox]');
        $boxes.each(function () { if (this.checked) picked.add(this.value); else picked.delete(this.value); });
        $('#ofrCheckAll').prop('checked', $boxes.length > 0 && $boxes.length === $boxes.filter(':checked').length);
        const n = picked.size;
        $('#ofrPrintSelected').prop('disabled', n === 0).text(n ? `Voucher Report (${n})` : 'Voucher Report');
    }
    //#endregion

    //#region Job
    function loadJob(params, editing) {
        const seq = ++loadSeq;
        $.getJSON(urls.load, params).done(function (res) {
            if (seq !== loadSeq) return;
            if (!res.success) { toastr.warning(res.message); clearJob(); return; }
            job = res;
            editingOfrNo = editing ? res.header.ofrNo : '';
            renderJob();
            if (editing) {
                reloadPending();
                document.getElementById('ofrJob').scrollIntoView({ behavior: 'smooth', block: 'start' });
            }
        }).fail(xhr => { if (seq === loadSeq) { toastr.error(failMessage(xhr)); clearJob(); } });
    }

    function renderJob() {
        const h = job.header;
        const meta = [['Requisition No.', h.ofrNo], ['Job No.', h.jobNo], ['Customer', h.customerName], ['Shipment Mode', h.shipmentMode], ['Invoice No.', h.invoiceNo],
            ['Requisition Date', date(h.ofrDate)], ['Qty', h.quantity], ['Weight', h.weight], ['L/C Value', h.lcValue], ['Material', h.materialDescription]];
        $('#ofrMeta').html(meta.map(([k, v]) => `<div><span class="k">${k}</span><span class="v" title="${esc(v)}">${esc(v ?? '') || '-'}</span></div>`).join(''));

        const vDate = date(h.voucherDate) || today();
        const picker = document.getElementById('ofrVoucherDate');
        if (picker._flatpickr) picker._flatpickr.setDate(vDate, false, 'd/m/Y'); else picker.value = vDate;

        renderLines();
        $('#ofrEmpty').prop('hidden', true);
        $('#ofrJobBody').prop('hidden', false);
        $('#ofrJobState').html(h.voucherNo ? `Editing ${esc(h.voucherNo)}` : 'New approval').attr('class', 'ofr-chip ' + (h.voucherNo ? 'info' : 'wait'));
        updateBulkAccounts();
        recalc();
    }

    const accountsOf = source => job.accounts.filter(a => a.source === source);
    function accountOptions(source, selected) {
        const list = accountsOf(source);
        if (!selected && list.length === 1) selected = list[0].value;
        if (!selected && source === 'Cash') selected = 'Cash';
        const known = list.some(a => a.value === selected);
        return (source === 'Cash' ? '' : '<option value="">Select account</option>') +
            list.map(a => `<option value="${esc(a.value)}"${a.value === selected ? ' selected' : ''}>${esc(a.text)}</option>`).join('') +
            (selected && !known ? `<option value="${esc(selected)}" selected>${esc(selected)} (not in Chart of Accounts)</option>` : '');
    }
    function sourceOptions(selected, optional) {
        return (optional ? '<option value="">Select</option>' : '') +
            ['Cash', 'Bank', 'Employee'].map(s => `<option${s === selected ? ' selected' : ''}>${s}</option>`).join('');
    }

    function renderLines() {
        const groups = [];
        job.lines.forEach(l => {
            let g = groups.find(x => x.name === l.serviceTypeName);
            if (!g) groups.push(g = { name: l.serviceTypeName, lines: [] });
            g.lines.push(l);
        });

        const L = (label, html, cls) => `<td data-label="${label}" class="${cls || ''}">${html}</td>`;
        let html = '';
        groups.forEach((g, gi) => {
            html += `<tr class="group" data-g="${gi}"><td class="head-cell" colspan="3">${esc(g.name)}</td>` +
                (isAdjust ? ['req', 'approved', 'adjust', 'amount', 'diff'] : ['req', 'amount'])
                    .map(k => `<td class="ofr-num s-${k}" data-label="${titles[k]}"></td>`).join('') +
                '<td class="void"></td><td class="void"></td></tr>';
            g.lines.forEach((l, i) => {
                const name = `<span class="head" title="${esc(l.headName)}">${esc(l.headName)}</span>` + (l.remarks ? `<span class="remark">${esc(l.remarks)}</span>` : '');
                const amount = isAdjust ? l.confirmAmount : l.approvedAmount;
                html += `<tr class="line" data-g="${gi}" data-id="${esc(l.detailsID)}" data-req="${l.reqAmount}" data-approved="${l.approvedAmount}" data-adjust="${l.adjustAmount}">` +
                    `<td class="sn text-center">${i + 1}</td>` + L('Expense Head', name, 'head-cell') + L('Receivable', esc(l.isReceivable), 'text-center') +
                    L(titles.req, money(l.reqAmount), 'ofr-num') +
                    (isAdjust ? L(titles.approved, money(l.approvedAmount), 'ofr-num') + L(titles.adjust, money(l.adjustAmount), 'ofr-num') : '') +
                    L(titles.amount, `<input type="number" step="0.01" min="0" class="js-amount" value="${Number(amount).toFixed(2)}" aria-label="${titles.amount}, ${esc(l.headName)}">`) +
                    (isAdjust ? L(titles.diff, '', 'ofr-num js-diff') : '') +
                    L(titles.source, `<select class="js-source" aria-label="${titles.source}, ${esc(l.headName)}">${sourceOptions(l.cashBank, isAdjust)}</select>`) +
                    L('Account', `<select class="js-account" aria-label="Account, ${esc(l.headName)}">${l.cashBank ? accountOptions(l.cashBank, l.bankAccount) : ''}</select>`) + '</tr>';
            });
        });
        $('#ofrLines tbody').html(html);
    }
    const titles = isAdjust
        ? { req: 'Req. Amount', approved: 'Approved', adjust: 'Adjust', amount: 'Confirm Amount', diff: 'Difference', source: 'Settled Through' }
        : { req: 'Req. Amount', amount: 'Approval Amount', source: 'Paid From' };

    function recalc() {
        const zero = () => ({ req: 0, approved: 0, adjust: 0, amount: 0, diff: 0 });
        const total = zero(), groups = {};
        $('#ofrLines tr.line').each(function () {
            const $r = $(this), v = { req: cents($r.data('req')), approved: cents($r.data('approved')), adjust: cents($r.data('adjust')), amount: cents($r.find('.js-amount').val()) || 0 };
            v.diff = v.amount - v.approved;
            const g = groups[$r.data('g')] = groups[$r.data('g')] || zero();
            Object.keys(total).forEach(k => { total[k] += v[k]; g[k] += v[k]; });

            if (isAdjust) {
                const $s = $r.find('.js-source'), $a = $r.find('.js-account');
                $r.find('.js-diff').text(v.diff ? (v.diff > 0 ? '+' : '') + moneyC(v.diff) : '-').toggleClass('up', v.diff > 0).toggleClass('down', v.diff < 0);
                $s.prop('disabled', !v.diff); $a.prop('disabled', !v.diff);
                if (!v.diff && $s.val()) { $s.val(''); $a.empty(); }
                $s.toggleClass('need', !!v.diff && !$s.val());
                $a.toggleClass('need', !!v.diff && !!$s.val() && !$a.val());
            } else {
                $r.find('.js-account').toggleClass('need', !$r.find('.js-account').val());
                $r.find('.js-amount').toggleClass('need', v.amount <= 0);
            }
        });
        const show = (k, c) => k === 'diff' && c > 0 ? '+' + moneyC(c) : moneyC(c);
        $('#ofrLines tr.group').each(function () { const g = groups[$(this).data('g')]; Object.keys(g).forEach(k => $(this).find('.s-' + k).text(show(k, g[k]))); });
        Object.keys(total).forEach(k => $('#ofrLines tfoot .s-' + k).text(show(k, total[k])));
        queuePreview();
    }

    function request() {
        return {
            ofrNo: job.header.ofrNo, voucherDate: $('#ofrVoucherDate').val(),
            lines: $('#ofrLines tr.line').map(function () {
                const $r = $(this), c = cents($r.find('.js-amount').val());
                return { id: String($r.data('id')), amount: isNaN(c) ? null : c / 100, source: $r.find('.js-source').val() || '', account: $r.find('.js-account').val() || '' };
            }).get()
        };
    }
    const post = (url, data) => $.ajax({ url: url, type: 'POST', contentType: 'application/json', data: JSON.stringify(data) });

    function updateBulkAccounts() { $('#ofrBulkAccount').html(accountOptions($('#ofrBulkSource').val(), '')); }

    function clearJob() {
        loadSeq++;
        clearTimeout(previewTimer);
        if (previewXhr) previewXhr.abort();
        job = null; editingOfrNo = '';
        $('#ofrJobBody').prop('hidden', true);
        $('#ofrEmpty').prop('hidden', false);
        $('#ofrJobState').empty().attr('class', '');
        $('#ofrPending input[type=radio]').prop('checked', false).closest('tr').removeClass('selected-row');
        setSave(false);
    }
    let canSave = false;
    const setSave = on => { canSave = on; $('#ofrSave').prop('disabled', saving); };
    //#endregion

    //#region Export and delete
    function exportReport(format) {
        const ofrs = selectedOfrs(), $btn = $('#ofrExport');
        if (!ofrs.length) { toastr.warning('Select at least one OFR No. in the bottom grid.'); return; }
        $btn.prop('disabled', true).find('span').text('Preparing');
        fetch(urls.exportReport, { method: 'POST', headers: { 'X-Requested-With': 'XMLHttpRequest' }, body: new URLSearchParams({ ofrNos: ofrs.join(','), format: format }) })
            .then(async function (res) {
                const type = res.headers.get('Content-Type') || '';
                if (!res.ok || type.includes('json') || type.includes('html')) {
                    const err = type.includes('json') ? await res.json() : null;
                    throw new Error((err && err.message) || 'The report could not be created. Sign in again or try later.');
                }
                const name = /filename="?([^";]+)/.exec(res.headers.get('Content-Disposition') || '');
                const link = document.createElement('a');
                link.href = URL.createObjectURL(await res.blob());
                link.download = name ? name[1] : 'Operational_Fund_Report.' + (format === 'pdf' ? 'pdf' : 'xlsx');
                document.body.appendChild(link); link.click(); link.remove();
                setTimeout(() => URL.revokeObjectURL(link.href), 60000);
                toastr.success(ofrs.length === 1 ? 'Report downloaded.' : `Report of ${ofrs.length} requisitions downloaded.`);
            })
            .catch(e => toastr.error(e.message))
            .finally(() => $btn.prop('disabled', false).find('span').text('Export'));
    }

    function askDelete() {
        const ofrs = selectedOfrs();
        if (!ofrs.length) { toastr.warning('Select at least one OFR No. in the bottom grid.'); return; }
        const list = ofrs.slice(0, 5).map(esc).join('<br>') + (ofrs.length > 5 ? `<br>and ${ofrs.length - 5} more` : '');
        $('#ofrConfirmText').html(`<p class="mb-2">Delete the ${isAdjust ? 'adjust approval' : 'approval'} and journal voucher of ${ofrs.length === 1 ? 'this requisition' : 'these ' + ofrs.length + ' requisitions'}?</p>` +
            `<p class="mb-2 fw-semibold">${list}</p><p class="mb-0">The requisition itself is kept and waits for approval again. Vouchers already approved in accounts cannot be deleted.</p>`);
        $('#ofrConfirmYes').data('ofrs', ofrs).prop('disabled', false);
        bootstrap.Modal.getOrCreateInstance(document.getElementById('ofrConfirm')).show();
    }
    function deleteApproval() {
        const $yes = $('#ofrConfirmYes').prop('disabled', true);
        post(urls.cancel, $yes.data('ofrs')).done(function (r) {
            bootstrap.Modal.getOrCreateInstance(document.getElementById('ofrConfirm')).hide();
            if (!r.success) { toastr.error(r.message, null, { timeOut: 10000 }); return; }
            toastr.success(r.message);
            unpick();
            clearJob();
            reloadPending();
            approvedTable.ajax.reload(null, false);
        }).fail(x => { $yes.prop('disabled', false); toastr.error(failMessage(x)); });
    }
    function unpick() { picked.clear(); $('#ofrApproved input[type=checkbox]').prop('checked', false).closest('tr').removeClass('selected-row'); updateSelected(); }
    //#endregion

    //#region Journal preview
    function journalHtml(v, opts) {
        opts = opts || {};
        const rows = v.lines.map(l => `<tr><td class="code">${esc(l.accCode)}</td><td class="${l.debit > 0 ? '' : 'cr-name'}">${l.debit > 0 ? esc(l.accName) + ' Dr.' : 'To ' + esc(l.accName)}</td>` +
            `<td class="ofr-num">${dash(l.debit)}</td><td class="ofr-num">${dash(l.credit)}</td></tr>`).join('');
        return `<div class="ofr-jv"><div class="ofr-jv-head"><strong>${esc(opts.title || 'Journal voucher')}</strong>` +
            `<span>${esc(v.voucherNo || 'Number is given on save')}</span><span class="ofr-hint">${date(v.voucherDate)}</span>${opts.chips || ''}<span class="end">${opts.end || ''}</span></div>` +
            '<table><colgroup><col class="code" style="width:170px"><col><col style="width:19%"><col style="width:19%"></colgroup>' +
            '<thead><tr><th class="code">Acc Code</th><th>Particulars</th><th class="ofr-num">Debit (Tk.)</th><th class="ofr-num">Credit (Tk.)</th></tr></thead><tbody>' + rows +
            `<tr class="total"><td class="code"></td><td>Total</td><td class="ofr-num">${money(v.totalDebit)}</td><td class="ofr-num">${money(v.totalCredit)}</td></tr></tbody></table>` +
            `<div class="narration">${v.amountInWords ? `<div><strong>In words:</strong> ${esc(v.amountInWords)}</div>` : ''}<strong>Narration:</strong> ${esc(v.narration)}</div></div>`;
    }
    function queuePreview() {
        setSave(false);
        clearTimeout(previewTimer);
        $('#ofrPreview .ofr-jv').addClass('busy');
        previewTimer = setTimeout(preview, 300);
    }
    function preview() {
        if (!job) return;
        if (previewXhr) previewXhr.abort();
        const xhr = previewXhr = post(urls.preview, request());
        xhr.done(function (r) {
            if (xhr !== previewXhr || !job) return;
            $('#ofrPreview').html(r.success
                ? journalHtml(r, { title: 'Journal voucher to be posted', chips: `<span class="ofr-chip info">${esc(r.caseText)}</span><span class="ofr-chip ok">Balanced</span>` })
                : `<div class="ofr-jv"><div class="ofr-jv-head"><strong>Journal voucher to be posted</strong></div><div class="message">${esc(r.message)}</div></div>`);
            setSave(r.success);
        }).fail(x => {
            if (x.statusText !== 'abort') $('#ofrPreview').html(`<div class="ofr-jv"><div class="message">${esc(failMessage(x))}</div></div>`);
        });
    }
    //#endregion

    //#region JV view and report
    const openReport = (ofrs, extra) => window.open(urls.report + '?ofrNos=' + encodeURIComponent([].concat(ofrs).join(',')) + (extra || ''), '_blank');

    function ledgerHtml(rows) {
        if (!rows.length) return '<div class="ofr-empty">This job has no ledger entries yet.</div>';
        const accounts = [];
        rows.forEach(r => { let a = accounts.find(x => x.code === r.accCode); if (!a) accounts.push(a = { code: r.accCode, name: r.accName, rows: [] }); a.rows.push(r); });
        const bal = b => b ? money(Math.abs(b)) + (b > 0 ? ' Dr' : ' Cr') : '-';
        return accounts.map(a => {
            const last = a.rows[a.rows.length - 1].balance;
            return `<div class="ofr-jv"><div class="ofr-jv-head"><strong>${esc(a.name)}</strong><span class="ofr-hint">${esc(a.code)}</span>` +
                `<span class="end ofr-chip ${last === 0 ? 'ok' : ''}">${last === 0 ? 'Closed' : 'Balance ' + bal(last)}</span></div><table>` +
                '<colgroup><col style="width:92px"><col style="width:125px"><col><col style="width:15%"><col style="width:15%"><col style="width:17%"></colgroup>' +
                '<thead><tr><th>Date</th><th>Voucher No.</th><th>Counter Head</th><th class="ofr-num">Debit</th><th class="ofr-num">Credit</th><th class="ofr-num">Balance</th></tr></thead><tbody>' +
                a.rows.map(r => `<tr title="${esc(r.narration)}"><td>${date(r.voucherDate)}</td><td>${esc(r.voucherNo)}</td><td>${esc(r.counterHead)}</td><td class="ofr-num">${dash(r.debit)}</td><td class="ofr-num">${dash(r.credit)}</td><td class="ofr-num">${bal(r.balance)}</td></tr>`).join('') +
                '</tbody></table></div>';
        }).join('');
    }

    function showJournal(ofrNo) {
        $('#ofrJvBody').html('<div class="ofr-empty">Loading</div>');
        $('#ofrJvTitle').text('Journal vouchers');
        bootstrap.Modal.getOrCreateInstance(document.getElementById('ofrJvModal')).show();
        $.getJSON(urls.journal, { ofrNo: ofrNo }).done(function (res) {
            if (!res.success) { $('#ofrJvBody').html(`<div class="ofr-empty">${esc(res.message)}</div>`); return; }
            const tab = v => v
                ? journalHtml(v, {
                    title: v.voucherTypeName, chips: `<span class="ofr-chip ${v.status === 'Approved' ? 'ok' : 'wait'}">${esc(v.status)}</span>`,
                    end: `<span class="ofr-hint">Prepared by ${esc(v.preparedBy)}</span>`
                }) : '<div class="ofr-empty">Not posted yet.</div>';
            const adv = res.vouchers.find(v => !v.isAdjust), adj = res.vouchers.find(v => v.isAdjust), any = adv || adj;
            $('#ofrJvTitle').text(any ? `Job ${any.jobNo}, ${any.customerName || ''}` : 'Journal vouchers');
            const tabs = [['Advance', tab(adv)], ['Adjustment', tab(adj)], ['Job ledger', ledgerHtml(res.ledger)]], on = isAdjust && adj ? 1 : 0;
            $('#ofrJvBody').html('<ul class="nav nav-tabs mb-2" role="tablist">' + tabs.map((t, i) => `<li class="nav-item" role="presentation"><button class="nav-link${i === on ? ' active' : ''}" data-bs-toggle="tab" data-bs-target="#ofrTab${i}" type="button" role="tab">${t[0]}</button></li>`).join('') +
                '</ul><div class="tab-content">' + tabs.map((t, i) => `<div class="tab-pane${i === on ? ' show active' : ''}" id="ofrTab${i}" role="tabpanel">${t[1]}</div>`).join('') + '</div>');
            $('#ofrJvPrint').data('ofr', ofrNo);
        }).fail(x => $('#ofrJvBody').html(`<div class="ofr-empty">${esc(failMessage(x))}</div>`));
    }
    //#endregion

    //#region Events
    $(function () {
        applyRange($('#ofrRange').val());
        ['#ofrFrom', '#ofrTo', '#ofrVoucherDate'].forEach(id => {
            const el = document.querySelector(id);
            if (window.flatpickr && !el._flatpickr) flatpickr(el, { dateFormat: 'd/m/Y', allowInput: true, maxDate: id === '#ofrVoucherDate' ? 'today' : null });
        });
        fillList('/OperationFund/GetEmpDD', '#ofrCustomer');
        fillList('/OperationFund/GetShipemtDD', '#ofrMode');
        fillList('/Cascading/GetCompanieBranchSelections', '#ofrBranch', 'All Branches', 'POST');
        fillList('/Cascading/GetPortName', '#ofrPort');
        startGrids();
        clearJob();
    });

    $(document)
        .on('change', '#ofrRange', function () { applyRange($(this).val()); reloadPending(); })
        .on('change', '#ofrFrom, #ofrTo, #ofrCustomer, #ofrMode, #ofrBranch, #ofrPort, #ofrStatus', reloadPending)
        .on('change', '#ofrPending input[type=radio]', function () {
            $('#ofrPending tr.selected-row').removeClass('selected-row');
            $(this).closest('tr').addClass('selected-row');
            loadJob({ jobNo: this.value }, false);
        })
        .on('click', '#ofrPending tbody tr', function (e) {          // the whole row selects the job
            if ($(e.target).is('input') || editingOfrNo) return;
            const r = $(this).find('input[type=radio]')[0];
            if (r && !r.checked) { r.checked = true; $(r).trigger('change'); }
        })
        .on('input', '#ofrLines .js-amount', recalc)
        .on('change', '#ofrLines .js-source', function () {
            $(this).closest('tr').find('.js-account').html(this.value ? accountOptions(this.value, '') : '');
            recalc();
        })
        .on('change', '#ofrLines .js-account, #ofrVoucherDate', () => job && recalc())
        .on('change', '#ofrBulkSource', updateBulkAccounts)
        .on('click', '#ofrBulkApply', function () {
            const source = $('#ofrBulkSource').val(), account = $('#ofrBulkAccount').val();
            if (!account) { toastr.warning('Select an account to apply.'); return; }
            let n = 0;
            $('#ofrLines tr.line').each(function () {
                const $s = $(this).find('.js-source');
                if ($s.prop('disabled')) return;
                $s.val(source); $(this).find('.js-account').html(accountOptions(source, account)); n++;
            });
            if (!n) toastr.info('No line has a difference to settle.');
            recalc();
        })
        .on('click', '#ofrSave', function () {
            if (saving) return;
            if (!job) { toastr.warning('Select a job first.'); return; }
            if (!canSave) { toastr.warning($('#ofrPreview .message').text() || 'The journal is being prepared. Try again in a moment.'); return; }
            saving = true; setSave(false);
            const ofrNo = job.header.ofrNo;
            post(urls.approve, request()).done(function (r) {
                saving = false;
                if (!r.success) { toastr.error(r.message); queuePreview(); return; }
                toastr.success(r.message + '<br><u>View voucher</u>', null, { timeOut: 8000, onclick: () => showJournal(ofrNo) });
                clearJob();
                reloadPending();
                approvedTable.ajax.reload(null, false);
            }).fail(x => { saving = false; toastr.error(failMessage(x)); queuePreview(); });
        })
        .on('click', '#ofrClear', function (e) {
            e.preventDefault();
            ['ofrCustomer', 'ofrMode', 'ofrPort', 'ofrStatus', 'ofrBranch'].forEach(id => window.clearCustomDropdownById && window.clearCustomDropdownById(id));
            applyRange($('#ofrRange').val());
            clearJob();
            unpick();
            reloadPending();
        })
        .on('click', '#ofrExportPdfBtn', e => { e.preventDefault(); exportReport('pdf'); })
        .on('click', '#ofrExportExcelBtn', e => { e.preventDefault(); exportReport('excel'); })
        .on('click', '#ofrDelete', askDelete)
        .on('click', '#ofrConfirmYes', deleteApproval)
        .on('click', '#ofrApproved .js-edit', function (e) { e.preventDefault(); loadJob({ ofrNo: $(this).data('id') }, true); })
        .on('click', '#ofrApproved .js-post', function () {
            loadJob({ ofrNo: $(this).data('ofr') }, true);
            toastr.info('Check the amounts and save. The voucher is posted with it.');
        })
        .on('click', '#ofrApproved .js-jv', function () { showJournal($(this).data('ofr')); })
        .on('click', '#ofrApproved .js-report', function () { openReport($(this).data('ofr')); })
        .on('change', '#ofrApproved input[type=checkbox]', updateSelected)
        .on('click', '#ofrPrintSelected', () => openReport(selectedOfrs()))
        .on('click', '#ofrJvPrint', function () {
            const ledger = $('#ofrTab2').hasClass('active');
            openReport($(this).data('ofr'), ledger ? '&type=ledger' : '&both=true');
        });
    //#endregion
})(jQuery);
