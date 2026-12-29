(function () {
    'use strict';

    var bellBtn = document.getElementById('notifBellBtn');
    if (!bellBtn) return;

    var badgeEl = document.getElementById('notifBadge');
    var listEl = document.getElementById('notifList');
    var markAllBtn = document.getElementById('notifMarkAllBtn');
    var manageLink = document.getElementById('notifManageLink');
    var filterTabs = document.querySelectorAll('.notif-filter-tab');
    var cachedItems = [];
    var currentUnread = 0;
    var activeFilter = 'all';

    function resolve(path) {
        if (!path) return '';
        if (typeof window.resolveUrl === 'function') {
            return window.resolveUrl(path);
        }
        var base = (window.appBaseUrl || '/').replace(/\/$/, '');
        return base + path;
    }

    function escapeHtml(text) {
        return String(text || '')
            .replace(/&/g, '&amp;')
            .replace(/</g, '&lt;')
            .replace(/>/g, '&gt;')
            .replace(/"/g, '&quot;')
            .replace(/'/g, '&#39;');
    }

    function iconForType(type) {
        switch ((type || 'Info').toLowerCase()) {
            case 'success': return 'bi-check-circle-fill';
            case 'warning': return 'bi-exclamation-triangle-fill';
            case 'error':   return 'bi-x-octagon-fill';
            default:        return 'bi-info-circle-fill';
        }
    }

    function formatRelativeTime(isoDate) {
        if (!isoDate) return '';
        var d = new Date(isoDate);
        if (isNaN(d.getTime())) return '';
        var diffSec = Math.floor((Date.now() - d.getTime()) / 1000);
        if (diffSec < 60) return 'Just now';
        if (diffSec < 3600) return Math.floor(diffSec / 60) + 'm ago';
        if (diffSec < 86400) return Math.floor(diffSec / 3600) + 'h ago';
        return d.toLocaleDateString('en-GB') + ' ' + d.toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' });
    }

    function ensureStack() {
        var stack = document.getElementById('gctlNotifStack');
        if (!stack) {
            stack = document.createElement('div');
            stack.id = 'gctlNotifStack';
            stack.setAttribute('aria-live', 'polite');
            document.body.appendChild(stack);
        }
        return stack;
    }

    function navigateToLink(link) {
        if (!link) return;
        window.location.href = link.startsWith('/') ? resolve(link) : link;
    }

    function markItemReadAndNavigate(id, link, liEl) {
        if (id) {
            fetch(resolve('/Notification/MarkRead?id=' + encodeURIComponent(id)), {
                method: 'POST',
                headers: { 'X-Requested-With': 'XMLHttpRequest' }
            })
                .then(function (r) { return r.ok ? r.json() : null; })
                .then(function (res) {
                    cachedItems.forEach(function (it) {
                        if (String(it.notificationId) === String(id)) it.isRead = true;
                    });
                    if (liEl) {
                        liEl.classList.remove('unread');
                        var dot = liEl.querySelector('.notif-unread-dot');
                        if (dot) dot.remove();
                    }
                    if (res && typeof res.unreadCount === 'number') {
                        setBadge(res.unreadCount);
                    } else {
                        setBadge(currentUnread - 1);
                    }
                    if (link) navigateToLink(link);
                })
                .catch(function () {
                    if (link) navigateToLink(link);
                });
        } else if (link) {
            navigateToLink(link);
        }
    }

    // Custom bottom-right notification card (NO Toastr)
    function showFloatingCard(payload) {
        if (!payload) return;
        var stack = ensureStack();
        var type = payload.notificationType || 'Info';
        var duration = type.toLowerCase() === 'error' ? 9000 : 7000;
        var link = payload.linkUrl || '';
        var linkLabel = link ? (link.split('/').filter(Boolean)[0] || 'page') : '';

        var card = document.createElement('div');
        card.className = 'gctl-notif-card';
        card.innerHTML =
            '<div class="gctl-notif-accent gctl-notif-accent-' + escapeHtml(type) + '"></div>' +
            '<div class="gctl-notif-inner">' +
                '<span class="notif-type-icon notif-type-' + escapeHtml(type) + '">' +
                    '<i class="bi ' + iconForType(type) + '"></i>' +
                '</span>' +
                '<div class="notif-body">' +
                    '<div class="notif-title">' + escapeHtml(payload.title) + '</div>' +
                    '<div class="notif-message">' + escapeHtml(payload.message) + '</div>' +
                    '<div class="notif-meta-row">' +
                        '<span class="notif-time">Just now</span>' +
                        (link ? '<span class="notif-open-pill">Open ' + escapeHtml(linkLabel) + ' <i class="bi bi-arrow-right-short"></i></span>' : '') +
                    '</div>' +
                '</div>' +
                '<button type="button" class="gctl-notif-close" aria-label="Close">&times;</button>' +
            '</div>' +
            '<div class="gctl-notif-progress-track">' +
                '<div class="gctl-notif-progress-bar gctl-notif-progress-' + escapeHtml(type) + '"></div>' +
            '</div>';

        stack.appendChild(card);

        // Cap visible stack at 4 cards
        while (stack.children.length > 4) {
            stack.removeChild(stack.firstChild);
        }

        var closed = false;
        var remaining = duration;
        var startedAt = Date.now();
        var timer = null;

        function dismiss() {
            if (closed) return;
            closed = true;
            if (timer) clearTimeout(timer);
            card.classList.add('is-closing');
            setTimeout(function () { card.remove(); }, 220);
        }

        function startTimer() {
            startedAt = Date.now();
            timer = setTimeout(dismiss, remaining);
        }

        card.addEventListener('mouseenter', function () {
            if (timer) {
                clearTimeout(timer);
                timer = null;
                remaining = Math.max(800, remaining - (Date.now() - startedAt));
            }
        });

        card.addEventListener('mouseleave', function () {
            if (!closed && !timer) startTimer();
        });

        var closeBtn = card.querySelector('.gctl-notif-close');
        if (closeBtn) {
            closeBtn.addEventListener('click', function (e) {
                e.stopPropagation();
                dismiss();
            });
        }

        card.addEventListener('click', function () {
            dismiss();
            if (link) {
                markItemReadAndNavigate(payload.notificationId, link, null);
            } else if (payload.notificationId) {
                markItemReadAndNavigate(payload.notificationId, '', null);
            }
        });

        startTimer();
    }

    function setBadge(count) {
        currentUnread = Math.max(0, parseInt(count, 10) || 0);
        if (!badgeEl) return;
        if (currentUnread > 0) {
            badgeEl.textContent = currentUnread > 99 ? '99+' : String(currentUnread);
            badgeEl.classList.remove('d-none');
        } else {
            badgeEl.classList.add('d-none');
        }
    }

    function renderList() {
        if (!listEl) return;
        var items = activeFilter === 'unread'
            ? cachedItems.filter(function (i) { return !i.isRead; })
            : cachedItems;

        if (!items || items.length === 0) {
            var emptyText = activeFilter === 'unread' ? 'You are all caught up!' : 'No notifications yet';
            listEl.innerHTML = '<li class="notif-empty"><i class="bi bi-bell-slash d-block fs-4 mb-1"></i>' + emptyText + '</li>';
            return;
        }

        listEl.innerHTML = items.map(function (item) {
            var type = item.notificationType || 'Info';
            var unreadClass = item.isRead ? '' : ' unread';
            var dot = item.isRead ? '' : '<span class="notif-unread-dot"></span>';
            var linkAttr = item.linkUrl ? ' data-link="' + escapeHtml(item.linkUrl) + '"' : '';
            var openPill = item.linkUrl
                ? '<span class="notif-open-pill">Open page <i class="bi bi-arrow-right-short"></i></span>'
                : '';
            return (
                '<li class="notif-item' + unreadClass + '" data-id="' + item.notificationId + '"' + linkAttr + '>' +
                    '<span class="notif-type-icon notif-type-' + escapeHtml(type) + '">' +
                        '<i class="bi ' + iconForType(type) + '"></i>' +
                    '</span>' +
                    '<div class="notif-body">' +
                        '<div class="notif-title">' + escapeHtml(item.title) + '</div>' +
                        '<div class="notif-message">' + escapeHtml(item.message) + '</div>' +
                        '<div class="notif-meta-row">' +
                            '<span class="notif-time">' + escapeHtml(formatRelativeTime(item.createdAt)) + '</span>' +
                            openPill +
                        '</div>' +
                    '</div>' +
                    dot +
                '</li>'
            );
        }).join('');
    }

    function loadNotifications() {
        fetch(resolve('/Notification/Mine?top=25'), {
            headers: { 'X-Requested-With': 'XMLHttpRequest' }
        })
            .then(function (r) { return r.ok ? r.json() : null; })
            .then(function (res) {
                if (!res) return;
                cachedItems = res.items || [];
                setBadge(res.unreadCount || 0);
                renderList();
            })
            .catch(function () { });
    }

    function checkAdminLink() {
        if (!manageLink) return;
        fetch(resolve('/Notification/IsAdmin'), {
            headers: { 'X-Requested-With': 'XMLHttpRequest' }
        })
            .then(function (r) { return r.ok ? r.json() : null; })
            .then(function (res) {
                if (res && res.isAdmin) {
                    manageLink.classList.remove('d-none');
                }
            })
            .catch(function () { });
    }

    if (filterTabs && filterTabs.length) {
        filterTabs.forEach(function (tab) {
            tab.addEventListener('click', function (e) {
                e.preventDefault();
                e.stopPropagation();
                activeFilter = tab.getAttribute('data-filter') || 'all';
                filterTabs.forEach(function (t) { t.classList.toggle('active', t === tab); });
                renderList();
            });
        });
    }

    if (listEl) {
        listEl.addEventListener('click', function (e) {
            var li = e.target.closest('.notif-item');
            if (!li) return;
            var id = li.getAttribute('data-id');
            var link = li.getAttribute('data-link');
            if (li.classList.contains('unread')) {
                markItemReadAndNavigate(id, link, li);
            } else if (link) {
                navigateToLink(link);
            }
        });
    }

    if (markAllBtn) {
        markAllBtn.addEventListener('click', function (e) {
            e.preventDefault();
            e.stopPropagation();
            fetch(resolve('/Notification/MarkAllRead'), {
                method: 'POST',
                headers: { 'X-Requested-With': 'XMLHttpRequest' }
            })
                .then(function (r) { return r.ok ? r.json() : null; })
                .then(function () {
                    cachedItems.forEach(function (i) { i.isRead = true; });
                    setBadge(0);
                    renderList();
                })
                .catch(function () { });
        });
    }

    bellBtn.addEventListener('click', function () {
        loadNotifications();
    });

    function startSignalR() {
        if (typeof signalR === 'undefined') return;
        var hubUrl = resolve('/hubs/notifications');
        var connection = new signalR.HubConnectionBuilder()
            .withUrl(hubUrl)
            .withAutomaticReconnect()
            .build();

        connection.on('ReceiveNotification', function (payload) {
            if (!payload) return;
            cachedItems.unshift(payload);
            if (cachedItems.length > 25) cachedItems.pop();
            setBadge(currentUnread + 1);
            renderList();
            showFloatingCard(payload);
        });

        connection.start().catch(function (err) {
            console.warn('NotificationHub connection failed:', err);
        });
    }

    // Expose globally so Notification admin page can also trigger a local preview
    window.gctlShowNotification = showFloatingCard;

    loadNotifications();
    checkAdminLink();
    startSignalR();
})();
