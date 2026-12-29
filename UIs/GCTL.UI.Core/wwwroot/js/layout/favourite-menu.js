(function () {
    'use strict';

    function escapeHtml(text) {
        return String(text || '')
            .replace(/&/g, '&amp;')
            .replace(/</g, '&lt;')
            .replace(/>/g, '&gt;')
            .replace(/"/g, '&quot;')
            .replace(/'/g, '&#39;');
    }

    function getActiveLeafMeta() {
        var activeLeaf = document.querySelector('.sidebar-menu .menu-item.is-leaf.direct-active:not(.fav-list-item) > .btn-fav-toggle[data-menu-id]');
        if (!activeLeaf) return null;
        var menuId = activeLeaf.getAttribute('data-menu-id');
        if (!menuId) return null;
        var link = activeLeaf.closest('.menu-item')?.querySelector('a.menu-link[href]');
        return {
            menuId: menuId,
            title: activeLeaf.getAttribute('data-title') || '',
            url: activeLeaf.getAttribute('data-url') || (link ? link.getAttribute('href') : '#'),
            isFavourite: activeLeaf.classList.contains('is-favourite')
        };
    }

    function syncToolbarButtons(menuId, isFav) {
        var meta = getActiveLeafMeta();
        if (!meta || String(meta.menuId) !== String(menuId)) return;
        document.querySelectorAll('.toolbar-btn-fav[data-toolbar-fav="true"]').forEach(function (btn) {
            btn.classList.toggle('is-favourite', isFav);
            btn.setAttribute('data-menu-id', meta.menuId);
            btn.setAttribute('title', isFav ? 'Remove from Favourite' : 'Add to Favourite');
            btn.setAttribute('aria-pressed', isFav ? 'true' : 'false');
            var label = btn.querySelector('span');
            if (label) label.textContent = isFav ? 'Favorited' : 'Favorite';
        });
    }

    function initToolbarButtons() {
        var toolbarBtns = document.querySelectorAll('.toolbar-btn-fav[data-toolbar-fav="true"]');
        if (!toolbarBtns.length) return;
        var meta = getActiveLeafMeta();
        toolbarBtns.forEach(function (btn) {
            if (!meta) {
                btn.disabled = true;
                btn.setAttribute('title', 'Page not available in sidebar menu');
                return;
            }
            btn.setAttribute('data-menu-id', meta.menuId);
            btn.classList.toggle('is-favourite', meta.isFavourite);
            btn.setAttribute('title', meta.isFavourite ? 'Remove from Favourite' : 'Add to Favourite');
            btn.setAttribute('aria-pressed', meta.isFavourite ? 'true' : 'false');
            var label = btn.querySelector('span');
            if (label) label.textContent = meta.isFavourite ? 'Favorited' : 'Favorite';
        });
    }

    function syncStarButtons(menuId, isFav) {
        var selector = '.btn-fav-toggle[data-menu-id="' + String(menuId).replace(/"/g, '\\"') + '"]';
        document.querySelectorAll(selector).forEach(function (btn) {
            btn.classList.toggle('is-favourite', isFav);
            btn.setAttribute('title', isFav ? 'Remove from Favourite' : 'Add to Favourite');
            btn.setAttribute('aria-label', isFav ? 'Remove from Favourite' : 'Add to Favourite');
            var icon = btn.querySelector('i');
            if (icon) {
                icon.className = isFav ? 'bi bi-star-fill' : 'bi bi-star';
            }
        });
        syncToolbarButtons(menuId, isFav);
    }

    function updateFavouriteGroup(menuId, title, url, isFav) {
        var list = document.getElementById('favourite-menu-list');
        var flyout = document.getElementById('favourite-flyout-list');
        var safeId = escapeHtml(menuId);
        var safeTitle = escapeHtml(title);
        var safeUrl = escapeHtml(url || '#');

        if (list) {
            var existing = list.querySelector('.fav-list-item[data-fav-menu-id="' + String(menuId).replace(/"/g, '\\"') + '"]');
            if (isFav) {
                var emptyRow = list.querySelector('.fav-empty-item');
                if (emptyRow) emptyRow.remove();

                if (!existing) {
                    var li = document.createElement('li');
                    li.className = 'menu-item rail-item tree-node is-leaf fav-list-item';
                    li.setAttribute('data-fav-menu-id', menuId);
                    li.innerHTML =
                        '<a class="menu-link rail-link tree-link d-flex align-items-center w-100" href="' + safeUrl + '">' +
                            '<span class="menu-text rail-text tree-text">' + safeTitle + '</span>' +
                        '</a>' +
                        '<button type="button" class="btn-fav-toggle is-favourite" data-menu-id="' + safeId + '" data-title="' + safeTitle + '" data-url="' + safeUrl + '" title="Remove from Favourite" aria-label="Remove from Favourite">' +
                            '<i class="bi bi-star-fill"></i>' +
                        '</button>';
                    list.appendChild(li);
                }
            } else {
                if (existing) existing.remove();
                if (!list.querySelector('.fav-list-item')) {
                    var emptyLi = document.createElement('li');
                    emptyLi.className = 'fav-empty-item';
                    emptyLi.innerHTML = '<span class="menu-text rail-text tree-text">No favourites yet</span>';
                    list.appendChild(emptyLi);
                }
            }
        }

        if (flyout) {
            var existingFlyout = flyout.querySelector('.fav-flyout-item[data-fav-menu-id="' + String(menuId).replace(/"/g, '\\"') + '"]');
            if (isFav) {
                var emptyFly = flyout.querySelector('.fav-flyout-empty');
                if (emptyFly) emptyFly.remove();

                if (!existingFlyout) {
                    var fLi = document.createElement('li');
                    fLi.className = 'flyout-item fav-flyout-item';
                    fLi.setAttribute('data-fav-menu-id', menuId);
                    fLi.innerHTML =
                        '<a class="flyout-link" href="' + safeUrl + '">' +
                            '<i class="bi bi-star-fill me-2 fav-leaf-star-inline"></i>' +
                            '<span class="flyout-text">' + safeTitle + '</span>' +
                        '</a>';
                    flyout.appendChild(fLi);
                }
            } else {
                if (existingFlyout) existingFlyout.remove();
                if (!flyout.querySelector('.fav-flyout-item')) {
                    var emptyFLi = document.createElement('li');
                    emptyFLi.className = 'flyout-item fav-flyout-empty';
                    emptyFLi.innerHTML = '<span class="flyout-text text-muted px-2 py-1 d-block">No favourites yet</span>';
                    flyout.appendChild(emptyFLi);
                }
            }
        }
    }

    document.addEventListener('click', function (e) {
        var toolbarBtn = e.target.closest('.toolbar-btn-fav[data-toolbar-fav="true"]');
        var btn = e.target.closest('.btn-fav-toggle') || toolbarBtn;
        if (!btn) return;

        e.preventDefault();
        e.stopPropagation();

        var menuId = btn.getAttribute('data-menu-id');
        var title = btn.getAttribute('data-title') || '';
        var url = btn.getAttribute('data-url') || '';

        if (toolbarBtn) {
            var meta = getActiveLeafMeta();
            if (!meta || btn.disabled) return;
            menuId = meta.menuId;
            title = meta.title;
            url = meta.url;
        } else {
            if (!menuId || btn.disabled) return;
            if (!url) {
                var link = btn.closest('.menu-item')?.querySelector('a.menu-link[href]');
                url = link ? link.getAttribute('href') : '#';
            }
        }

        btn.disabled = true;

        var endpoint = (typeof window.resolveUrl === 'function')
            ? window.resolveUrl('/FavouriteMenu/Toggle')
            : '/FavouriteMenu/Toggle';

        fetch(endpoint, {
            method: 'POST',
            headers: {
                'Content-Type': 'application/json',
                'X-Requested-With': 'XMLHttpRequest'
            },
            body: JSON.stringify({ menuId: menuId })
        })
            .then(function (resp) { return resp.json(); })
            .then(function (res) {
                if (res && res.success) {
                    syncStarButtons(menuId, res.isFavourite);
                    updateFavouriteGroup(menuId, title, url, res.isFavourite);
                } else if (window.toastr) {
                    toastr.error((res && res.message) || 'Could not update favourite.');
                }
            })
            .catch(function () {
                if (window.toastr) {
                    toastr.error('Failed to update favourite.');
                }
            })
            .finally(function () {
                btn.disabled = false;
            });
    });

    if (document.readyState === 'loading') {
        document.addEventListener('DOMContentLoaded', initToolbarButtons);
    } else {
        initToolbarButtons();
    }
})();
