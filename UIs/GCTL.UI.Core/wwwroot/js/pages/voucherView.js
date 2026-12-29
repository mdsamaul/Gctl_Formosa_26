/* Journal preview, JV view and Voucher Report of Bill Entry and Payment Receive Entry.
   Needs the partial _OfrVoucherModal and ofr-approval.css.

   const view = VoucherView({ controller: '/JobBillEntry', grid: '#BillHistoryTable', preview: '#billPreview', request: () => ({...}) });
   view.queue()        refresh the journal preview after a change
   view.show(key)      JV view of one bill or payment */
window.VoucherView = function (options) {
    'use strict';
    const $ = jQuery;
    const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
    const money = v => (Number(v) || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
    const date = v => { if (!v) return ''; const d = new Date(v); return isNaN(d) ? '' : d.toLocaleDateString('en-GB'); };
    const dash = v => Number(v) ? money(v) : '-';          // hyphen in place of 0.00
    const failText = 'The server did not respond. Check your connection and try again.';
    const breakable = s => esc(s).replace(/([\/_])/g, '$1<wbr>');      // long numbers wrap after / or _, never inside a number
    const chip = s => `<span class="ofr-chip ${String(s).startsWith('Approved') ? 'ok' : 'wait'}">${esc(s)}</span>`;

    /* ---------- grid cells ---------- */
    window.gctlRenderers = window.gctlRenderers || {};
    Object.assign(window.gctlRenderers, {
        avText: v => `<span title="${esc(v)}">${esc(v)}</span>`,
        avFull: v => `<span class="ofr-full">${esc(v)}</span>`,
        avDate: date,
        avMoney: v => v == null ? '' : `<span class="ofr-num">${money(v)}</span>`,
        avDue: v => Number(v) > 0 ? `<span class="ofr-num text-danger">${money(v)}</span>` : '<span class="ofr-chip ok">Paid</span>',
        avId: v => `<span class="ofr-id" title="${esc(v)}">${breakable(v)}</span>`,
        /* voucher number, status and the two views in one cell */
        avVoucher: (v, t, row) => {
            const key = esc(row.paymentReceiveId || row.billNo);
            if (!v) return '<span class="ofr-v"><span class="ofr-chip">No voucher</span><button type="button" class="ofr-act js-av-post" title="Open this record and save it to post the voucher">Post</button></span>';
            return `<span class="ofr-v"><span class="ofr-v-no">${esc(v)}</span>${chip(row.voucherStatus || row.status)}<span class="ofr-v-act">` +
                `<button type="button" class="ofr-act js-av-jv" data-key="${key}" title="View the journal voucher and ledger">JV</button><button type="button" class="ofr-act js-av-report" data-key="${key}" title="Open the Voucher Report">Voucher</button></span></span>`;
        }
    });

    /* ---------- journal ---------- */
    function journal(v, o) {
        o = o || {};
        return `<div class="ofr-jv"><div class="ofr-jv-head"><strong>${esc(o.title || v.voucherTypeName)}</strong><span>${esc(v.voucherNo || 'Number is given on save')}</span>` +
            `<span class="ofr-hint">${date(v.voucherDate)}</span>${o.chips || ''}<span class="end ofr-hint">${o.end || ''}</span></div>` +
            '<table><colgroup><col class="code" style="width:170px"><col><col style="width:19%"><col style="width:19%"></colgroup>' +
            '<thead><tr><th class="code">Acc Code</th><th>Particulars</th><th class="ofr-num">Debit (Tk.)</th><th class="ofr-num">Credit (Tk.)</th></tr></thead><tbody>' +
            v.lines.map(l => `<tr><td class="code">${esc(l.accCode)}</td><td class="${l.debit > 0 ? '' : 'cr-name'}">${l.debit > 0 ? esc(l.accName) + ' Dr.' : 'To ' + esc(l.accName)}</td>` +
                `<td class="ofr-num">${dash(l.debit)}</td><td class="ofr-num">${dash(l.credit)}</td></tr>`).join('') +
            `<tr class="total"><td class="code"></td><td>Total</td><td class="ofr-num">${money(v.totalDebit)}</td><td class="ofr-num">${money(v.totalCredit)}</td></tr></tbody></table>` +
            `<div class="narration">${v.amountInWords ? `<div><strong>In words:</strong> ${esc(v.amountInWords)}</div>` : ''}<strong>Narration:</strong> ${esc(v.narration)}</div></div>`;
    }

    function ledger(rows) {
        if (!rows.length) return '<div class="ofr-empty">No ledger entries yet.</div>';
        const bal = b => b ? money(Math.abs(b)) + (b > 0 ? ' Dr' : ' Cr') : '-', groups = [];
        rows.forEach(r => { let g = groups.find(x => x.code === r.accCode); if (!g) groups.push(g = { code: r.accCode, name: r.accName, rows: [] }); g.rows.push(r); });
        return groups.map(g => {
            const last = g.rows[g.rows.length - 1].balance;
            return `<div class="ofr-jv"><div class="ofr-jv-head"><strong>${esc(g.code)}</strong><span class="ofr-hint">${esc(g.name)}</span>` +
                `<span class="end ofr-chip ${last === 0 ? 'ok' : ''}">${last === 0 ? 'Fully paid' : last > 0 ? 'Due ' + money(last) : 'Advance ' + money(-last)}</span></div>` +
                '<table><colgroup><col style="width:92px"><col style="width:135px"><col><col style="width:14%"><col style="width:14%"><col style="width:17%"></colgroup>' +
                '<thead><tr><th>Date</th><th>Voucher No.</th><th>Particulars</th><th class="ofr-num">Debit</th><th class="ofr-num">Credit</th><th class="ofr-num">Balance</th></tr></thead><tbody>' +
                g.rows.map(r => `<tr title="${esc(r.narration)}"><td>${date(r.voucherDate)}</td><td>${esc(r.voucherNo)}</td><td>${esc(r.counterHead)}</td><td class="ofr-num">${dash(r.debit)}</td><td class="ofr-num">${dash(r.credit)}</td><td class="ofr-num">${bal(r.balance)}</td></tr>`).join('') +
                '</tbody></table></div>';
        }).join('');
    }

    /* ---------- live preview ---------- */
    let timer = null, xhr = null;
    const $preview = $(options.preview);
    const message = text => $preview.html(`<div class="ofr-jv"><div class="ofr-jv-head"><strong>Voucher to be posted</strong></div><div class="message">${esc(text)}</div></div>`);
    function clear() {
        clearTimeout(timer);
        if (xhr) xhr.abort();
        xhr = null;
        $preview.html(`<div class="ofr-empty">${esc(options.hint)}</div>`);
    }
    function preview() {
        const data = options.request();
        if (!data) { clear(); return; }
        if (xhr) xhr.abort();
        const current = xhr = $.ajax({ url: options.controller + '/PreviewJournal', type: 'POST', contentType: 'application/json', data: JSON.stringify(data) });
        current.done(r => {
            if (current !== xhr) return;
            if (options.onPreview) options.onPreview(r);
            if (!r.success) { message(r.message); return; }
            $preview.html(journal(r, { title: r.voucherTypeName + ' to be posted', chips: '<span class="ofr-chip ok">Balanced</span>', end: esc(r.caseText) }));
        }).fail(x => { if (x.statusText !== 'abort') message(failText); });
    }
    function queue() {
        clearTimeout(timer);
        $preview.find('.ofr-jv').addClass('busy');
        timer = setTimeout(preview, 350);
    }

    /* ---------- JV view and report ---------- */
    const openReport = (keys, isLedger) => window.open(options.controller + '/VoucherReport?keys=' + encodeURIComponent([].concat(keys).join('|')) + (isLedger ? '&type=ledger' : ''), '_blank');

    function show(key) {
        const $body = $('#ofrJvBody').html('<div class="ofr-empty">Loading</div>');
        $('#ofrJvTitle').text('Voucher');
        bootstrap.Modal.getOrCreateInstance(document.getElementById('ofrJvModal')).show();
        $.getJSON(options.controller + '/JournalView', { key: key }).done(res => {
            if (!res.success) { $body.html(`<div class="ofr-empty">${esc(res.message)}</div>`); return; }
            const v = res.vouchers[0];
            $('#ofrJvTitle').text(`${v.referenceNo}, ${v.customerName || ''}`);
            $body.html('<ul class="nav nav-tabs mb-2" role="tablist">' +
                ['Voucher', 'Bill ledger'].map((t, i) => `<li class="nav-item" role="presentation"><button class="nav-link${i ? '' : ' active'}" data-bs-toggle="tab" data-bs-target="#avTab${i}" type="button" role="tab">${t}</button></li>`).join('') +
                `</ul><div class="tab-content"><div class="tab-pane show active" id="avTab0" role="tabpanel">${journal(v, { chips: chip(v.status), end: 'Prepared by ' + esc(v.preparedBy) })}</div>` +
                `<div class="tab-pane" id="avTab1" role="tabpanel">${ledger(res.ledger)}</div></div>`);
            $('#ofrJvPrint').data('key', key);
        }).fail(() => $body.html(`<div class="ofr-empty">${failText}</div>`));
    }

    /* ---------- bottom grid ---------- */
    const checked = () => $(options.grid).find('tbody input[type=checkbox]:checked').map((i, c) => c.value).get();
    function refresh() {
        const n = checked().length;
        $(options.printButton).prop('disabled', !n).text(n ? `Voucher Report (${n})` : 'Voucher Report');
    }
    /* column titles for the card layout on phones and tablets */
    function labelCells() {
        $(this).find('tbody td:nth-child(2) > a').each(function () { $(this).addClass('ofr-id').html(breakable($(this).text())); });
        const titles = $(this).find('thead th').map((i, th) => $('<i>').html($(th).html().replace(/<br[^>]*>/gi, ' ')).text().trim()).get();
        $(this).find('tbody tr').each(function () { $(this).children('td:not([colspan])').each((i, td) => td.setAttribute('data-label', titles[i] || '')); });
    }
    $(document)
        .on('draw.dt', [options.grid].concat(options.labelGrids || []).join(', '), labelCells)
        .on('draw.dt', options.grid, refresh)
        .on('change', options.grid + ' input[type=checkbox]', refresh)
        .on('click', options.grid + ' .js-av-jv', function (e) { e.stopPropagation(); show(String($(this).data('key'))); })
        .on('click', options.grid + ' .js-av-report', function (e) { e.stopPropagation(); openReport(String($(this).data('key'))); })
        .on('click', options.grid + ' .js-av-post', function (e) {
            e.stopPropagation();
            $(this).closest('tr').find('a.custom-grid-link').first().trigger('click');
            toastr.info('Check the record and save it. The voucher is posted with it.');
        })
        .on('click', options.printButton, () => openReport(checked()))
        /* toolbar Export: PDF opens the Voucher Report, Excel downloads the same vouchers */
        .on('click', options.exportPdf + ', ' + options.exportExcel, function (e) {
            e.preventDefault();
            const keys = checked();
            if (!keys.length) { toastr.warning('Select at least one record in the bottom grid.'); return; }
            if ($(this).is(options.exportPdf)) openReport(keys);
            else window.location = options.controller + '/VoucherExcel?keys=' + encodeURIComponent(keys.join('|'));
        })
        .on('click', '#ofrJvPrint', function () { openReport($(this).data('key'), $('#avTab1').hasClass('active')); });

    clear();
    return { queue: queue, clear: clear, show: show };
};
