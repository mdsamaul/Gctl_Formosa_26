(function () {
    'use strict';

    // ------------------------------------------------------------------
    // 1) Silent JS / AJAX Error Ring Buffer (last 10 errors)
    // ------------------------------------------------------------------
    var errorBuffer = [];
    var MAX_ERRORS = 10;

    function stripSensitiveParams(rawUrl) {
        if (!rawUrl) return '';
        try {
            var qIdx = rawUrl.indexOf('?');
            if (qIdx < 0) return rawUrl;
            var path = rawUrl.substring(0, qIdx);
            var params = new URLSearchParams(rawUrl.substring(qIdx + 1));
            var sensitive = ['token', 'access_token', 'id_token', 'code', 'password', 'pwd', 'key', 'apikey', 'api_key', 'secret', 'auth', 'session', 'sessionid', 'sig', 'signature'];
            sensitive.forEach(function (k) {
                if (params.has(k)) params.set(k, '[REDACTED]');
            });
            var qs = params.toString();
            return qs ? (path + '?' + qs) : path;
        } catch (e) {
            return String(rawUrl).split('?')[0];
        }
    }

    function pushError(entry) {
        entry.time = new Date().toISOString();
        errorBuffer.push(entry);
        if (errorBuffer.length > MAX_ERRORS) errorBuffer.shift();
    }

    window.addEventListener('error', function (evt) {
        pushError({ type: 'js', msg: String(evt.message || 'Script error'), src: stripSensitiveParams(evt.filename || ''), line: evt.lineno || 0 });
    });

    window.addEventListener('unhandledrejection', function (evt) {
        pushError({ type: 'promise', msg: String((evt.reason && evt.reason.message) || evt.reason || 'Promise rejection') });
    });

    if (window.jQuery) {
        jQuery(document).ajaxError(function (_e, xhr, settings) {
            if (xhr && xhr.status >= 400) {
                pushError({
                    type: 'ajax',
                    status: xhr.status,
                    url: stripSensitiveParams(settings && settings.url ? settings.url : '')
                });
            }
        });
    }

    // ------------------------------------------------------------------
    // 2) Helpers
    // ------------------------------------------------------------------
    function resolve(path) {
        if (typeof window.resolveUrl === 'function') return window.resolveUrl(path);
        return (window.appBaseUrl || '/').replace(/\/$/, '') + path;
    }

    function esc(text) {
        return String(text || '')
            .replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')
            .replace(/"/g, '&quot;').replace(/'/g, '&#39;');
    }

    function newGuid() {
        if (window.crypto && crypto.randomUUID) return crypto.randomUUID();
        return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, function (c) {
            var r = Math.random() * 16 | 0, v = c === 'x' ? r : (r & 0x3 | 0x8);
            return v.toString(16);
        });
    }

    function notifyUser(title, message, type) {
        if (typeof window.gctlShowNotification === 'function') {
            window.gctlShowNotification({ title: title, message: message, notificationType: type || 'Info' });
        } else {
            alert(title + ': ' + message);
        }
    }

    // ------------------------------------------------------------------
    // 3) Unread Badge Sync
    // ------------------------------------------------------------------
    var badgeEl = document.getElementById('supportUnreadBadge');
    function refreshSupportBadge() {
        if (!badgeEl) return;
        fetch(resolve('/Support/UnreadCount'), { headers: { 'X-Requested-With': 'XMLHttpRequest' } })
            .then(function (r) { return r.ok ? r.json() : null; })
            .then(function (res) {
                if (!res) return;
                var cnt = parseInt(res.unreadCount, 10) || 0;
                if (cnt > 0) {
                    badgeEl.textContent = cnt > 99 ? '99+' : String(cnt);
                    badgeEl.classList.remove('d-none');
                } else {
                    badgeEl.classList.add('d-none');
                }
            })
            .catch(function () { });
    }
    window.gctlRefreshSupportBadge = refreshSupportBadge;
    refreshSupportBadge();

    // ------------------------------------------------------------------
    // 4) Quick Report Modal + Files + Solid Black Box Redaction Canvas
    // ------------------------------------------------------------------
    var quickBtn = document.getElementById('supportQuickBtn');
    var modalEl = document.getElementById('supportQuickModal');
    if (!quickBtn || !modalEl) return;

    var formEl = document.getElementById('supportQuickForm');
    var fileInput = document.getElementById('supportFileInput');
    var dropzone = document.getElementById('supportDropzone');
    var fileListEl = document.getElementById('supportFileList');
    var captureBtn = document.getElementById('supportCaptureBtn');
    var submitBtn = document.getElementById('supportSubmitBtn');

    var selectedFiles = []; // { id, file, isImage, previewUrl, edited }
    var activeClientRequestId = newGuid();

    // Native browser screen capture only — hide button completely on plain HTTP or unsupported browsers
    var canScreenCapture = !!(window.location.protocol === 'https:' && window.isSecureContext && navigator.mediaDevices && navigator.mediaDevices.getDisplayMedia);
    if (captureBtn && !canScreenCapture) {
        captureBtn.classList.add('d-none');
    }

    function addFile(file, isFromCapture) {
        if (!file) return;
        var maxBytes = 10 * 1024 * 1024;
        if (file.size > maxBytes) {
            notifyUser('File Too Large', file.name + ' exceeds 10 MB.', 'Warning');
            return;
        }
        var isImage = /^image\//i.test(file.type || '');
        var item = {
            id: newGuid(),
            file: file,
            isImage: isImage,
            previewUrl: isImage ? URL.createObjectURL(file) : null,
            edited: false
        };
        selectedFiles.push(item);
        renderFileList();
        if (isFromCapture && isImage) {
            openRedactionEditor(item.id);
        }
    }

    function renderFileList() {
        if (!fileListEl) return;
        if (selectedFiles.length === 0) {
            fileListEl.innerHTML = '';
            return;
        }
        fileListEl.innerHTML = selectedFiles.map(function (item) {
            var thumb = item.previewUrl
                ? '<img src="' + item.previewUrl + '" alt="preview" />'
                : '<i class="bi bi-file-earmark-text fs-4 text-secondary"></i>';
            var markBtn = item.isImage
                ? '<button type="button" class="btn btn-outline-dark btn-sm py-0 px-2" data-edit-id="' + item.id + '"><i class="bi bi-bounding-box me-1"></i>' + (item.edited ? 'Marked' : 'Mark / Blackout') + '</button>'
                : '';
            return (
                '<div class="support-file-chip">' +
                    thumb +
                    '<div class="flex-grow-1 min-w-0">' +
                        '<div class="fw-semibold text-truncate">' + esc(item.file.name) + '</div>' +
                        '<div class="text-muted" style="font-size:11px;">' + Math.round(item.file.size / 1024) + ' KB' + (item.edited ? ' · Flattened redacted copy' : '') + '</div>' +
                    '</div>' +
                    markBtn +
                    '<button type="button" class="btn btn-outline-danger btn-sm py-0 px-2" data-remove-id="' + item.id + '">&times;</button>' +
                '</div>'
            );
        }).join('');
    }

    if (fileListEl) {
        fileListEl.addEventListener('click', function (e) {
            var rem = e.target.closest('[data-remove-id]');
            if (rem) {
                var id = rem.getAttribute('data-remove-id');
                selectedFiles = selectedFiles.filter(function (x) {
                    if (x.id === id) {
                        if (x.previewUrl) URL.revokeObjectURL(x.previewUrl);
                        return false;
                    }
                    return true;
                });
                renderFileList();
                return;
            }
            var ed = e.target.closest('[data-edit-id]');
            if (ed) {
                openRedactionEditor(ed.getAttribute('data-edit-id'));
            }
        });
    }

    if (dropzone && fileInput) {
        dropzone.addEventListener('click', function () { fileInput.click(); });
        fileInput.addEventListener('change', function () {
            Array.from(fileInput.files || []).forEach(function (f) { addFile(f, false); });
            fileInput.value = '';
        });
        dropzone.addEventListener('dragover', function (e) { e.preventDefault(); dropzone.classList.add('is-dragover'); });
        dropzone.addEventListener('dragleave', function () { dropzone.classList.remove('is-dragover'); });
        dropzone.addEventListener('drop', function (e) {
            e.preventDefault();
            dropzone.classList.remove('is-dragover');
            Array.from((e.dataTransfer && e.dataTransfer.files) || []).forEach(function (f) { addFile(f, false); });
        });
    }

    // Ctrl+V clipboard paste inside modal
    modalEl.addEventListener('paste', function (e) {
        var items = (e.clipboardData && e.clipboardData.items) || [];
        for (var i = 0; i < items.length; i++) {
            if (items[i].type && items[i].type.indexOf('image/') === 0) {
                var blob = items[i].getAsFile();
                if (blob) {
                    var ext = blob.type.split('/')[1] || 'png';
                    var file = new File([blob], 'screenshot-' + Date.now() + '.' + ext, { type: blob.type });
                    addFile(file, false);
                }
            }
        }
    });

    // 1-click browser screenshot capture (HTTPS only)
    // Temporarily hides #supportQuickModal + backdrop so the real page underneath is captured cleanly
    if (captureBtn && canScreenCapture) {
        captureBtn.addEventListener('click', function () {
            var quickModal = bootstrap.Modal.getOrCreateInstance(modalEl);

            function restoreModal() {
                if (!modalEl.classList.contains('show')) {
                    quickModal.show();
                }
            }

            var started = false;
            var onHidden = function () {
                if (started) return;
                started = true;
                modalEl.removeEventListener('hidden.bs.modal', onHidden);

                // Small paint delay so backdrop fade is completely gone before capture
                setTimeout(function () {
                    navigator.mediaDevices.getDisplayMedia({ video: true, audio: false })
                        .then(function (stream) {
                            var video = document.createElement('video');
                            video.srcObject = stream;
                            video.play().then(function () {
                                setTimeout(function () {
                                    var c = document.createElement('canvas');
                                    c.width = video.videoWidth;
                                    c.height = video.videoHeight;
                                    c.getContext('2d').drawImage(video, 0, 0);
                                    stream.getTracks().forEach(function (t) { t.stop(); });
                                    c.toBlob(function (blob) {
                                        restoreModal();
                                        if (blob) {
                                            addFile(new File([blob], 'capture-' + Date.now() + '.png', { type: 'image/png' }), true);
                                        }
                                    }, 'image/png');
                                }, 200);
                            }).catch(function () {
                                stream.getTracks().forEach(function (t) { t.stop(); });
                                restoreModal();
                            });
                        })
                        .catch(function () {
                            // User cancelled browser capture prompt — bring modal right back
                            restoreModal();
                        });
                }, 120);
            };

            captureBtn.disabled = true;
            captureBtn.innerHTML = '<span class="spinner-border spinner-border-sm me-1"></span>Capturing...';
            modalEl.addEventListener('hidden.bs.modal', onHidden);
            quickModal.hide();
        });
    }

    // ------------------------------------------------------------------
    // 5) Canvas Markup Editor (Red highlight box + SOLID BLACK #000000 box)
    //    Uploads ONLY the flattened edited image — never the original!
    // ------------------------------------------------------------------
    var redactModalEl = document.getElementById('supportRedactModal');
    var canvas = document.getElementById('supportRedactCanvas');
    var saveRedactBtn = document.getElementById('supportRedactSaveBtn');
    var clearRedactBtn = document.getElementById('supportRedactClearBtn');
    var editingItemId = null;
    var baseImage = null;
    var shapes = []; // { tool: 'box' | 'blackout', x, y, w, h }
    var drawing = false;
    var startX = 0, startY = 0;
    var currentTool = 'box';

    document.querySelectorAll('input[name="supportRedactTool"]').forEach(function (radio) {
        radio.addEventListener('change', function () {
            currentTool = this.value;
        });
    });

    function redrawCanvas(tempShape) {
        if (!canvas || !baseImage) return;
        var ctx = canvas.getContext('2d');
        ctx.clearRect(0, 0, canvas.width, canvas.height);
        ctx.drawImage(baseImage, 0, 0);

        var drawOne = function (s) {
            if (s.tool === 'blackout') {
                // Solid irreversible black rectangle (never blur/pixelate)
                ctx.fillStyle = '#000000';
                ctx.fillRect(s.x, s.y, s.w, s.h);
            } else {
                ctx.strokeStyle = '#ef4444';
                ctx.lineWidth = Math.max(3, Math.round(canvas.width / 320));
                ctx.strokeRect(s.x, s.y, s.w, s.h);
            }
        };

        shapes.forEach(drawOne);
        if (tempShape) drawOne(tempShape);
    }

    function canvasPoint(e) {
        var rect = canvas.getBoundingClientRect();
        return {
            x: (e.clientX - rect.left) * (canvas.width / rect.width),
            y: (e.clientY - rect.top) * (canvas.height / rect.height)
        };
    }

    if (canvas) {
        canvas.addEventListener('mousedown', function (e) {
            if (!baseImage) return;
            drawing = true;
            var pt = canvasPoint(e);
            startX = pt.x;
            startY = pt.y;
        });
        canvas.addEventListener('mousemove', function (e) {
            if (!drawing) return;
            var pt = canvasPoint(e);
            redrawCanvas({ tool: currentTool, x: startX, y: startY, w: pt.x - startX, h: pt.y - startY });
        });
        window.addEventListener('mouseup', function (e) {
            if (!drawing) return;
            drawing = false;
            var pt = canvasPoint(e);
            var w = pt.x - startX, h = pt.y - startY;
            if (Math.abs(w) > 4 && Math.abs(h) > 4) {
                shapes.push({ tool: currentTool, x: startX, y: startY, w: w, h: h });
            }
            redrawCanvas();
        });
    }

    if (clearRedactBtn) {
        clearRedactBtn.addEventListener('click', function () {
            shapes = [];
            redrawCanvas();
        });
    }

    function openRedactionEditor(itemId) {
        if (!redactModalEl || !canvas) return;
        var item = selectedFiles.find(function (x) { return x.id === itemId; });
        if (!item || !item.previewUrl) return;

        editingItemId = itemId;
        shapes = [];
        var img = new Image();
        img.onload = function () {
            baseImage = img;
            canvas.width = img.naturalWidth;
            canvas.height = img.naturalHeight;
            redrawCanvas();
            bootstrap.Modal.getOrCreateInstance(redactModalEl).show();
        };
        img.src = item.previewUrl;
    }

    if (saveRedactBtn) {
        saveRedactBtn.addEventListener('click', function () {
            if (!canvas || !editingItemId) return;
            redrawCanvas();
            canvas.toBlob(function (blob) {
                if (!blob) return;
                var idx = selectedFiles.findIndex(function (x) { return x.id === editingItemId; });
                if (idx >= 0) {
                    var old = selectedFiles[idx];
                    var baseName = old.file.name.replace(/\.[^.]+$/, '') || 'screenshot';
                    var flattenedFile = new File([blob], baseName + '-marked.png', { type: 'image/png' });
                    if (old.previewUrl) URL.revokeObjectURL(old.previewUrl);
                    // Replace original completely — original is NEVER uploaded
                    selectedFiles[idx] = {
                        id: old.id,
                        file: flattenedFile,
                        isImage: true,
                        previewUrl: URL.createObjectURL(flattenedFile),
                        edited: true
                    };
                    renderFileList();
                }
                bootstrap.Modal.getInstance(redactModalEl)?.hide();
            }, 'image/png');
        });
    }

    // Open Quick Report Modal
    quickBtn.addEventListener('click', function () {
        activeClientRequestId = newGuid();
        var ctxUrl = document.getElementById('supportCtxUrl');
        var ctxPage = document.getElementById('supportCtxPage');
        if (ctxUrl) ctxUrl.textContent = stripSensitiveParams(window.location.href);
        if (ctxPage) ctxPage.textContent = document.title || window.location.pathname;
        bootstrap.Modal.getOrCreateInstance(modalEl).show();
    });

    // Submit ticket with DB-backed ClientRequestId double-submit guard
    if (formEl) {
        formEl.addEventListener('submit', function (e) {
            e.preventDefault();
            if (submitBtn.disabled) return;

            var title = (document.getElementById('supportTitle').value || '').trim();
            var desc = (document.getElementById('supportDescription').value || '').trim();
            if (!title || !desc) {
                notifyUser('Validation', 'Please enter both a subject and description.', 'Warning');
                return;
            }

            var fd = new FormData();
            fd.append('ClientRequestId', activeClientRequestId);
            fd.append('Title', title);
            fd.append('Description', desc);
            fd.append('RecordRef', (document.getElementById('supportRecordRef').value || '').trim());
            fd.append('Category', document.getElementById('supportCategory').value || 'Bug');
            fd.append('Urgency', document.getElementById('supportUrgency').value || 'Normal');
            fd.append('PageUrl', stripSensitiveParams(window.location.href));
            fd.append('PageName', (document.title || window.location.pathname).replace(/\s*-\s*Formosa.*$/i, '').trim());
            fd.append('BrowserInfo', navigator.userAgent + ' | ' + window.innerWidth + 'x' + window.innerHeight);
            if (errorBuffer.length > 0) {
                fd.append('ErrorLogJson', JSON.stringify(errorBuffer));
            }
            selectedFiles.forEach(function (item) {
                fd.append('Files', item.file, item.file.name);
            });

            var origHtml = submitBtn.innerHTML;
            submitBtn.disabled = true;
            submitBtn.innerHTML = '<span class="spinner-border spinner-border-sm me-1"></span>Sending...';

            fetch(resolve('/Support/CreateTicket'), {
                method: 'POST',
                body: fd,
                headers: { 'X-Requested-With': 'XMLHttpRequest' }
            })
                .then(function (r) { return r.json(); })
                .then(function (res) {
                    if (res && res.success) {
                        var tc = res.ticket ? res.ticket.tc : '';
                        notifyUser(
                            'Support Ticket Sent',
                            res.message || 'Sent to developer.',
                            'Success'
                        );
                        formEl.reset();
                        selectedFiles.forEach(function (x) { if (x.previewUrl) URL.revokeObjectURL(x.previewUrl); });
                        selectedFiles = [];
                        renderFileList();
                        activeClientRequestId = newGuid();
                        bootstrap.Modal.getInstance(modalEl)?.hide();
                        refreshSupportBadge();
                        if (typeof window.gctlReloadSupportTickets === 'function') {
                            window.gctlReloadSupportTickets(tc);
                        }
                    } else {
                        notifyUser('Error', (res && res.message) || 'Could not submit ticket.', 'Error');
                    }
                })
                .catch(function () {
                    notifyUser('Error', 'Network error while submitting support ticket.', 'Error');
                })
                .finally(function () {
                    submitBtn.disabled = false;
                    submitBtn.innerHTML = origHtml;
                });
        });
    }
})();
