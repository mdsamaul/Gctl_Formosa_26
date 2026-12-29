/* Keeps every grid inside its card, with no sideways scrolling.
   ofr-approval.css and account-posting.css hide less important columns on smaller screens;
   this gives their width to the columns that stay. Load it before the page script. */
(function ($) {
    'use strict';
    const selector = 'table.custom-grid-table';

    function fit(table) {
        const cols = table.querySelectorAll(':scope > colgroup > col'), heads = table.querySelectorAll(':scope > thead > tr:first-child > th');
        if (!cols.length || cols.length !== heads.length || !table.clientWidth || window.innerWidth <= 900) return;   // 900px and below: cards
        const shown = [...heads].map(h => getComputedStyle(h).display !== 'none');
        const percent = [...heads].map(h => /%$/.test(h.style.width) ? parseFloat(h.style.width) : 0);
        const total = percent.reduce((sum, p, i) => sum + (shown[i] ? p : 0), 0);
        const fixed = [...heads].reduce((sum, h, i) => sum + (shown[i] && !percent[i] ? parseFloat(h.style.width) || 45 : 0), 0);
        if (!total) return;
        const share = 1 - fixed / table.clientWidth;
        cols.forEach((c, i) => {
            c.style.display = shown[i] ? '' : 'none';
            if (percent[i]) c.style.width = (percent[i] / total * share * 100).toFixed(3) + '%';
        });
    }

    let timer = null;
    $(document).on('draw.dt column-sizing.dt', selector, function () { fit(this); });
    $(window).on('resize', function () { clearTimeout(timer); timer = setTimeout(() => $(selector).each(function () { fit(this); }), 150); });
})(jQuery);
