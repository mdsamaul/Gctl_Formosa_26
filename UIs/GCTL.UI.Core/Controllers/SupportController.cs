using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net;
using System.Security.Claims;
using System.Text;
using System.Threading.Tasks;
using GCTL.Core.ViewModels.Notifications;
using GCTL.Core.ViewModels.Support;
using GCTL.Service.EmailService;
using GCTL.Service.Notifications;
using GCTL.Service.Support;
using GCTL.UI.Core.Hubs;
using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Authentication.Cookies;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;

namespace GCTL.UI.Core.Controllers;

[Authorize(AuthenticationSchemes = "Cookies,SupportDevCookie")]
public class SupportController : Controller
{
    public const string DevScheme = "SupportDevCookie";

    private readonly ISupportService _supportService;
    private readonly INotificationService _notificationService;
    private readonly IHubContext<NotificationHub> _notificationHub;
    private readonly IHubContext<SupportChatHub> _supportHub;
    private readonly IWebHostEnvironment _env;
    private readonly IServiceScopeFactory _scopeFactory;
    private readonly ILogger<SupportController> _logger;

    public SupportController(
        ISupportService supportService,
        INotificationService notificationService,
        IHubContext<NotificationHub> notificationHub,
        IHubContext<SupportChatHub> supportHub,
        IWebHostEnvironment env,
        IServiceScopeFactory scopeFactory,
        ILogger<SupportController> logger)
    {
        _supportService = supportService;
        _notificationService = notificationService;
        _notificationHub = notificationHub;
        _supportHub = supportHub;
        _env = env;
        _scopeFactory = scopeFactory;
        _logger = logger;
    }

    private sealed class ActorInfo
    {
        public bool IsSupportDev { get; set; }
        public bool IsErpAdmin { get; set; }
        public bool IsPrivileged => IsSupportDev || IsErpAdmin;
        public decimal DeveloperTC { get; set; }
        public string IdentityKey { get; set; } = string.Empty; // ERP username OR "dev:{DevUsername}"
        public string DisplayName { get; set; } = string.Empty;
        public string? CompanyCode { get; set; }
    }

    // Prefer SupportDevCookie when both cookies exist in the same browser
    private async Task<ActorInfo> ResolveActorAsync()
    {
        var devAuth = await HttpContext.AuthenticateAsync(DevScheme);
        if (devAuth.Succeeded && devAuth.Principal != null)
        {
            var tcStr = devAuth.Principal.FindFirst("DeveloperTC")?.Value;
            var stampStr = devAuth.Principal.FindFirst("SecurityStamp")?.Value;
            var devUser = devAuth.Principal.FindFirst("DevUsername")?.Value ?? string.Empty;
            var fullName = devAuth.Principal.FindFirst("FullName")?.Value ?? devUser;

            if (decimal.TryParse(tcStr, out var devTc) &&
                Guid.TryParse(stampStr, out var stamp) &&
                await _supportService.ValidateDeveloperStampAsync(devTc, stamp))
            {
                return new ActorInfo
                {
                    IsSupportDev = true,
                    DeveloperTC = devTc,
                    IdentityKey = $"dev:{devUser}",
                    DisplayName = fullName
                };
            }
        }

        var erpAuth = await HttpContext.AuthenticateAsync(CookieAuthenticationDefaults.AuthenticationScheme);
        if (erpAuth.Succeeded && erpAuth.Principal?.Identity?.Name is { Length: > 0 } erpUser)
        {
            var isAdmin = await _supportService.IsErpAdminAsync(erpUser);
            return new ActorInfo
            {
                IsErpAdmin = isAdmin,
                IdentityKey = erpUser,
                DisplayName = erpUser,
                CompanyCode = erpAuth.Principal.FindFirst("CompanyCode")?.Value
            };
        }

        return new ActorInfo();
    }

    private string CurrentIp => HttpContext.Connection.RemoteIpAddress?.ToString() ?? string.Empty;
    private string StorageRoot => Path.Combine(_env.ContentRootPath, "App_Data", "SupportAttachments");
    private string GetBaseUrl() => $"{Request.Scheme}://{Request.Host}{Request.PathBase}".TrimEnd('/');

    // =========================================================================
    // Standalone Developer Login / Logout (NO Core_UserInfo / HRM_Employee)
    // =========================================================================
    [AllowAnonymous]
    [HttpGet]
    public async Task<IActionResult> DevLogin()
    {
        var devAuth = await HttpContext.AuthenticateAsync(DevScheme);
        if (devAuth.Succeeded)
            return RedirectToAction(nameof(Index));
        return View();
    }

    [AllowAnonymous]
    [HttpPost]
    [ValidateAntiForgeryToken]
    public async Task<IActionResult> DevLogin(string username, string password)
    {
        var auth = await _supportService.AuthenticateDeveloperAsync(username, password);
        if (!auth.Success || auth.Developer == null)
        {
            ViewBag.Error = auth.ErrorMessage;
            ViewBag.Username = username;
            return View();
        }

        var dev = auth.Developer;
        var claims = new List<Claim>
        {
            new(ClaimTypes.Name, $"dev:{dev.DevUsername}"),
            new("DevUsername", dev.DevUsername),
            new("FullName", dev.FullName),
            new("DeveloperTC", dev.TC.ToString("0")),
            new("SecurityStamp", dev.SecurityStamp.ToString()),
            new("IsSupportDev", "1")
        };

        var identity = new ClaimsIdentity(claims, DevScheme);
        var principal = new ClaimsPrincipal(identity);
        await HttpContext.SignInAsync(DevScheme, principal, new AuthenticationProperties
        {
            IsPersistent = false,
            ExpiresUtc = DateTimeOffset.UtcNow.AddHours(8)
        });

        return RedirectToAction(nameof(Index));
    }

    [HttpPost]
    [ValidateAntiForgeryToken]
    public async Task<IActionResult> DevLogout()
    {
        await HttpContext.SignOutAsync(DevScheme);
        return RedirectToAction(nameof(DevLogin));
    }

    // =========================================================================
    // Main Support Center / Developer Inbox View
    // =========================================================================
    [HttpGet]
    public async Task<IActionResult> Index(decimal? ticketTC = null)
    {
        var actor = await ResolveActorAsync();
        if (string.IsNullOrEmpty(actor.IdentityKey)) return RedirectToAction(nameof(DevLogin));

        var settings = await _supportService.GetSettingsAsync();

        // Populate ViewBag.LoginUser so _Layout.cshtml displays username cleanly for ERP users
        ViewBag.LoginUser = actor.DisplayName;
        ViewBag.IsDeveloper = actor.IsPrivileged;
        ViewBag.IsSupportDevSession = actor.IsSupportDev;
        ViewBag.IsErpAdmin = actor.IsErpAdmin;
        ViewBag.CurrentDeveloperTC = actor.DeveloperTC;
        ViewBag.CurrentUser = actor.IdentityKey;
        ViewBag.InitialTicketTC = ticketTC;
        ViewBag.MaxFileSizeMb = settings.MaxFileSizeMb;
        ViewBag.AllowedExtensions = settings.AllowedExtensions;
        return View();
    }

    [HttpGet]
    public async Task<IActionResult> UnreadCount()
    {
        var actor = await ResolveActorAsync();
        if (string.IsNullOrEmpty(actor.IdentityKey)) return Unauthorized();
        var count = await _supportService.GetTotalUnreadCountAsync(actor.IdentityKey, actor.IsPrivileged, actor.IsSupportDev);
        return Ok(new { unreadCount = count, isDeveloper = actor.IsPrivileged });
    }

    [HttpGet]
    public async Task<IActionResult> Tickets(string? status = null, string? urgency = null, string? search = null)
    {
        var actor = await ResolveActorAsync();
        if (string.IsNullOrEmpty(actor.IdentityKey)) return Unauthorized();
        var tickets = await _supportService.GetTicketsAsync(actor.IdentityKey, actor.IsPrivileged, status, urgency, search, actor.IsSupportDev);
        return Ok(new { isDeveloper = actor.IsPrivileged, tickets });
    }

    [HttpGet]
    public async Task<IActionResult> TicketDetail(decimal id)
    {
        var actor = await ResolveActorAsync();
        if (string.IsNullOrEmpty(actor.IdentityKey)) return Unauthorized();
        var detail = await _supportService.GetTicketDetailAsync(id, actor.IdentityKey, actor.IsPrivileged, actor.IsSupportDev);
        if (detail == null) return NotFound(new { success = false, message = "Ticket not found or access denied." });

        await _supportService.MarkTicketReadAsync(id, actor.IdentityKey);
        return Ok(new { success = true, isDeveloper = actor.IsPrivileged, detail });
    }

    [HttpPost]
    [RequestSizeLimit(60 * 1024 * 1024)]
    public async Task<IActionResult> CreateTicket([FromForm] CreateTicketForm form)
    {
        var actor = await ResolveActorAsync();
        if (string.IsNullOrEmpty(actor.IdentityKey)) return Unauthorized();

        if (form == null || string.IsNullOrWhiteSpace(form.Title) || string.IsNullOrWhiteSpace(form.Description))
            return BadRequest(new { success = false, message = "Title and Description are required." });

        var settings = await _supportService.GetSettingsAsync();
        var allowedExts = ParseAllowedExtensions(settings.AllowedExtensions);
        var maxBytes = Math.Max(1, settings.MaxFileSizeMb) * 1024L * 1024L;
        Guid? clientReqId = Guid.TryParse(form.ClientRequestId, out var parsedGuid) ? parsedGuid : null;

        var result = await _supportService.CreateTicketAsync(new SupportTicketCreateRequest
        {
            ClientRequestId = clientReqId,
            Title = form.Title,
            Description = form.Description,
            RecordRef = form.RecordRef,
            Category = form.Category ?? "Bug",
            Urgency = form.Urgency ?? "Normal",
            PageUrl = form.PageUrl,
            PageName = form.PageName,
            BrowserInfo = form.BrowserInfo,
            ErrorLogJson = form.ErrorLogJson,
            CompanyCode = actor.CompanyCode,
            LUser = actor.IdentityKey,
            LIP = CurrentIp
        });

        if (!result.Success || result.Ticket == null)
            return BadRequest(new { success = false, message = result.Message });

        if (result.WasDuplicate)
            return Ok(result);

        var savedAtts = await SaveUploadedFilesAsync(result.Ticket.TC, null, result.Ticket.TicketCode, form.Files, allowedExts, maxBytes, actor.IdentityKey);
        if (savedAtts.Count > 0)
        {
            await _supportService.SaveAttachmentsAsync(savedAtts);
            result.Attachments = savedAtts;
        }

        // Notify live developers via SupportChatHub
        await _supportHub.Clients.Group(SupportChatHub.DevsGroup)
            .SendAsync("SupportTicketCreated", result.Ticket);

        // Notify ERP Admins via Notification Engine (external devs are notified via email + SupportChatHub)
        var adminUsers = await _supportService.GetErpAdminUsernamesAsync();
        if (adminUsers.Count > 0)
        {
            var notifRes = await _notificationService.SendAsync(new SendNotificationRequest
            {
                UniqueKey = $"SUP-NEW-{result.Ticket.TicketCode}",
                Title = $"New {result.Ticket.UrgencyLabel} Ticket: {result.Ticket.TicketCode}",
                Message = $"{actor.DisplayName}: {result.Ticket.Title}",
                NotificationType = result.Ticket.Urgency == "Urgent" ? "Error" : (result.Ticket.Urgency == "Low" ? "Info" : "Warning"),
                LinkUrl = $"/Support/Index?ticketTC={result.Ticket.TC:0}",
                TargetType = "User",
                TargetUsers = adminUsers,
                CreatedBy = actor.IdentityKey
            });
            if (notifRes.Success && !notifRes.WasDuplicate && notifRes.Payload != null)
            {
                foreach (var admin in notifRes.Recipients)
                {
                    await _notificationHub.Clients.Group(NotificationHub.UserGroup(admin))
                        .SendAsync("ReceiveNotification", notifRes.Payload);
                }
            }
        }

        // Background email using GroupCC (Lead in To, others in CC) or Individual
        var routing = await _supportService.GetNewTicketEmailRoutingAsync();
        if (routing.To.Count > 0 || routing.Cc.Count > 0)
        {
            var baseUrl = GetBaseUrl();
            var ticketSnapshot = result.Ticket;
            var maxEmailBytes = Math.Max(1, settings.MaxEmailTotalMb) * 1024L * 1024L;
            _ = Task.Run(() => SendRoutedTicketEmailAsync(routing, ticketSnapshot, savedAtts, maxEmailBytes, baseUrl));
        }

        return Ok(result);
    }

    [HttpPost]
    [RequestSizeLimit(60 * 1024 * 1024)]
    public async Task<IActionResult> SendMessage([FromForm] SendMessageForm form)
    {
        var actor = await ResolveActorAsync();
        if (string.IsNullOrEmpty(actor.IdentityKey)) return Unauthorized();
        if (form == null || form.TicketTC <= 0 || string.IsNullOrWhiteSpace(form.MessageText))
            return BadRequest(new { success = false, message = "Message text is required." });

        var ticket = await _supportService.GetTicketAsync(form.TicketTC);
        if (ticket == null) return NotFound(new { success = false, message = "Ticket not found." });

        if (!actor.IsPrivileged && !string.Equals(ticket.LUser, actor.IdentityKey, StringComparison.OrdinalIgnoreCase))
            return Forbid();

        var isInternal = actor.IsSupportDev && form.IsInternalNote;
        var senderRole = actor.IsPrivileged ? "Developer" : "User";

        var settings = await _supportService.GetSettingsAsync();
        var allowedExts = ParseAllowedExtensions(settings.AllowedExtensions);
        var maxBytes = Math.Max(1, settings.MaxFileSizeMb) * 1024L * 1024L;

        var msg = await _supportService.AddMessageAsync(form.TicketTC, actor.IdentityKey, senderRole, form.MessageText, isInternal, CurrentIp);
        var savedAtts = await SaveUploadedFilesAsync(ticket.TC, msg.TC, ticket.TicketCode, form.Files, allowedExts, maxBytes, actor.IdentityKey);
        if (savedAtts.Count > 0)
        {
            await _supportService.SaveAttachmentsAsync(savedAtts);
            msg.Attachments = savedAtts;
        }

        await _supportService.MarkTicketReadAsync(ticket.TC, actor.IdentityKey);

        if (isInternal)
        {
            await _supportHub.Clients.Group(SupportChatHub.TicketDevGroup(ticket.TC))
                .SendAsync("SupportMessageReceived", msg);
            return Ok(new { success = true, message = msg });
        }

        await _supportHub.Clients.Group(SupportChatHub.TicketPublicGroup(ticket.TC))
            .SendAsync("SupportMessageReceived", msg);

        // Notify ERP user owner or ERP Admins via Notification Engine
        var erpTargets = actor.IsPrivileged
            ? (ticket.LUser.StartsWith("dev:", StringComparison.OrdinalIgnoreCase) ? new List<string>() : new List<string> { ticket.LUser })
            : await _supportService.GetErpAdminUsernamesAsync();

        erpTargets = erpTargets
            .Where(u => !string.Equals(u, actor.IdentityKey, StringComparison.OrdinalIgnoreCase))
            .Distinct(StringComparer.OrdinalIgnoreCase)
            .ToList();

        if (erpTargets.Count > 0)
        {
            var notifRes = await _notificationService.SendAsync(new SendNotificationRequest
            {
                Title = $"New Reply on {ticket.TicketCode}",
                Message = $"{actor.DisplayName}: {(msg.MessageText.Length > 120 ? msg.MessageText.Substring(0, 120) + "..." : msg.MessageText)}",
                NotificationType = "Info",
                LinkUrl = $"/Support/Index?ticketTC={ticket.TC:0}",
                TargetType = "User",
                TargetUsers = erpTargets,
                CreatedBy = actor.IdentityKey
            });

            if (notifRes.Success && notifRes.Payload != null)
            {
                foreach (var recipient in notifRes.Recipients)
                {
                    await _notificationHub.Clients.Group(NotificationHub.UserGroup(recipient))
                        .SendAsync("ReceiveNotification", notifRes.Payload);
                }
            }
        }

        if (settings.AutoEmailOnReply)
        {
            var baseUrl = GetBaseUrl();
            var maxEmailBytes = Math.Max(1, settings.MaxEmailTotalMb) * 1024L * 1024L;
            if (actor.IsPrivileged)
            {
                var userEmail = await _supportService.GetUserEmailAsync(ticket.LUser);
                if (!string.IsNullOrWhiteSpace(userEmail))
                {
                    var r = new SupportEmailRouting { To = new List<string> { userEmail }, Mode = "Individual" };
                    _ = Task.Run(() => SendReplyEmailAsync(r, ticket, msg, savedAtts, maxEmailBytes, baseUrl));
                }
            }
            else
            {
                var r = await _supportService.GetNewTicketEmailRoutingAsync();
                if (r.To.Count > 0 || r.Cc.Count > 0)
                    _ = Task.Run(() => SendReplyEmailAsync(r, ticket, msg, savedAtts, maxEmailBytes, baseUrl));
            }
        }

        return Ok(new { success = true, message = msg });
    }

    [HttpPost]
    public async Task<IActionResult> UpdateStatus([FromBody] SupportStatusUpdateRequest request)
    {
        var actor = await ResolveActorAsync();
        if (string.IsNullOrEmpty(actor.IdentityKey)) return Unauthorized();
        if (request == null || request.TicketTC <= 0)
            return BadRequest(new { success = false, message = "Invalid request." });

        var (success, error) = await _supportService.UpdateStatusAsync(
            request.TicketTC, request.Status, actor.IdentityKey, actor.IsPrivileged, request.ResolutionNote, CurrentIp);

        if (!success) return BadRequest(new { success = false, message = error });

        var ticket = await _supportService.GetTicketAsync(request.TicketTC);
        await _supportHub.Clients.Group(SupportChatHub.TicketPublicGroup(request.TicketTC))
            .SendAsync("SupportStatusChanged", new
            {
                ticketTC = request.TicketTC,
                status = request.Status,
                resolutionNote = ticket?.ResolutionNote,
                resolvedAt = ticket?.ResolvedAt
            });

        if (ticket != null && string.Equals(request.Status, "Resolved", StringComparison.OrdinalIgnoreCase))
        {
            if (!ticket.LUser.StartsWith("dev:", StringComparison.OrdinalIgnoreCase))
            {
                var notifRes = await _notificationService.SendAsync(new SendNotificationRequest
                {
                    Title = $"Solved: {ticket.TicketCode}",
                    Message = $"{ticket.ResolutionNote}",
                    NotificationType = "Success",
                    LinkUrl = $"/Support/Index?ticketTC={ticket.TC:0}",
                    TargetType = "User",
                    TargetUsers = new List<string> { ticket.LUser },
                    CreatedBy = actor.IdentityKey
                });

                if (notifRes.Success && notifRes.Payload != null)
                {
                    await _notificationHub.Clients.Group(NotificationHub.UserGroup(ticket.LUser))
                        .SendAsync("ReceiveNotification", notifRes.Payload);
                }
            }

            var settings = await _supportService.GetSettingsAsync();
            if (settings.EmailUserOnResolve)
            {
                var userEmail = await _supportService.GetUserEmailAsync(ticket.LUser);
                if (!string.IsNullOrWhiteSpace(userEmail))
                {
                    var baseUrl = GetBaseUrl();
                    _ = Task.Run(() => SendResolvedEmailAsync(userEmail, ticket, baseUrl));
                }
            }
        }

        return Ok(new { success = true, status = request.Status, resolutionNote = ticket?.ResolutionNote });
    }

    // =========================================================================
    // Multi-Developer Assignments (Dev & ERP Admin)
    // =========================================================================
    [HttpGet]
    public async Task<IActionResult> ActiveDevelopers()
    {
        var actor = await ResolveActorAsync();
        if (!actor.IsPrivileged) return Forbid();
        var devs = await _supportService.GetDevelopersAsync(activeOnly: true);
        return Ok(devs.Select(d => new { d.TC, d.DevUsername, d.FullName, d.Email, d.IsLead }));
    }

    [HttpPost]
    public async Task<IActionResult> AssignDevelopers([FromBody] SupportTicketAssignDevsRequest request)
    {
        var actor = await ResolveActorAsync();
        if (!actor.IsPrivileged) return Forbid();
        await _supportService.SetTicketDevelopersAsync(request.TicketTC, request.DeveloperTCs ?? new(), actor.IdentityKey);
        var assigned = await _supportService.GetTicketDevelopersAsync(request.TicketTC);
        await _supportHub.Clients.Group(SupportChatHub.DevsGroup)
            .SendAsync("SupportAssignmentChanged", new { ticketTC = request.TicketTC, assignedDevelopers = assigned });
        return Ok(new { success = true, assignedDevelopers = assigned });
    }

    [HttpPost]
    public async Task<IActionResult> ClaimTicket(decimal ticketTC)
    {
        var actor = await ResolveActorAsync();
        if (!actor.IsSupportDev || actor.DeveloperTC <= 0)
            return BadRequest(new { success = false, message = "Only Developer accounts can claim a ticket." });

        await _supportService.ClaimTicketAsync(ticketTC, actor.DeveloperTC, actor.IdentityKey);
        var assigned = await _supportService.GetTicketDevelopersAsync(ticketTC);
        await _supportHub.Clients.Group(SupportChatHub.DevsGroup)
            .SendAsync("SupportAssignmentChanged", new { ticketTC, assignedDevelopers = assigned });
        return Ok(new { success = true, assignedDevelopers = assigned });
    }

    // =========================================================================
    // Developer Management Tab (ERP Admin-ONLY — soft deactivate, never delete)
    // =========================================================================
    [HttpGet]
    public async Task<IActionResult> Developers()
    {
        var actor = await ResolveActorAsync();
        if (!actor.IsErpAdmin) return Forbid();
        return Ok(await _supportService.GetDevelopersAsync(activeOnly: false));
    }

    [HttpPost]
    public async Task<IActionResult> SaveDeveloper([FromBody] SaveSupportDeveloperRequest request)
    {
        var actor = await ResolveActorAsync();
        if (!actor.IsErpAdmin) return Forbid();
        var (ok, msg, dev) = await _supportService.SaveDeveloperAsync(request, actor.IdentityKey, CurrentIp);
        if (!ok) return BadRequest(new { success = false, message = msg });
        return Ok(new { success = true, message = msg, developer = dev });
    }

    [HttpPost]
    public async Task<IActionResult> SetDeveloperActive(decimal developerTC, bool isActive)
    {
        var actor = await ResolveActorAsync();
        if (!actor.IsErpAdmin) return Forbid();

        var (ok, msg, affected) = await _supportService.SetDeveloperActiveAsync(developerTC, isActive, actor.IdentityKey, CurrentIp);
        if (!ok) return BadRequest(new { success = false, message = msg });

        if (!isActive)
        {
            // Force-disconnect any live SignalR sessions for this deactivated dev
            await _supportHub.Clients.Group(SupportChatHub.DevUserGroup(developerTC))
                .SendAsync("SupportForceDisconnect", "Your developer account was deactivated.");

            if (affected.Count > 0)
            {
                var leadEmails = await _supportService.GetLeadDeveloperEmailsAsync();
                if (leadEmails.Count > 0)
                {
                    var baseUrl = GetBaseUrl();
                    _ = Task.Run(() => SendNeedsReassignmentEmailAsync(leadEmails, affected, baseUrl));
                }
            }
        }

        return Ok(new { success = true, message = msg, affectedTickets = affected });
    }

    [HttpPost]
    public async Task<IActionResult> ResetDeveloperPassword([FromBody] ResetDeveloperPasswordRequest request)
    {
        var actor = await ResolveActorAsync();
        if (!actor.IsErpAdmin) return Forbid();

        var (ok, msg) = await _supportService.ResetDeveloperPasswordAsync(request.DeveloperTC, request.NewPassword, actor.IdentityKey, CurrentIp);
        if (!ok) return BadRequest(new { success = false, message = msg });

        await _supportHub.Clients.Group(SupportChatHub.DevUserGroup(request.DeveloperTC))
            .SendAsync("SupportForceDisconnect", "Your password was reset. Please sign in again.");

        return Ok(new { success = true, message = msg });
    }

    [HttpGet]
    public async Task<IActionResult> Attachment(decimal id)
    {
        var actor = await ResolveActorAsync();
        if (string.IsNullOrEmpty(actor.IdentityKey)) return Unauthorized();

        var att = await _supportService.GetAttachmentAsync(id);
        if (att == null) return NotFound();

        var ticket = await _supportService.GetTicketAsync(att.TicketTC);
        if (ticket == null) return NotFound();

        if (!actor.IsPrivileged && !string.Equals(ticket.LUser, actor.IdentityKey, StringComparison.OrdinalIgnoreCase))
            return Forbid();
        if (att.IsInternalNote && !actor.IsSupportDev)
            return Forbid();

        var fullPath = Path.GetFullPath(Path.Combine(StorageRoot, att.StoragePath));
        var rootFull = Path.GetFullPath(StorageRoot);
        if (!fullPath.StartsWith(rootFull, StringComparison.OrdinalIgnoreCase) || !System.IO.File.Exists(fullPath))
            return NotFound();

        var safeName = Path.GetFileName(att.OriginalFileName);
        if (string.IsNullOrWhiteSpace(safeName)) safeName = att.StoredFileName;
        var contentType = string.IsNullOrWhiteSpace(att.ContentType) ? "application/octet-stream" : att.ContentType;
        return PhysicalFile(fullPath, contentType, safeName);
    }

    [HttpGet]
    public async Task<IActionResult> MonthlySummary(int? year = null, int? month = null)
    {
        var actor = await ResolveActorAsync();
        if (!actor.IsPrivileged) return Forbid();
        var now = DateTime.Now;
        var y = year.HasValue && year.Value >= 2020 && year.Value <= 2100 ? year.Value : now.Year;
        var m = month.HasValue && month.Value >= 1 && month.Value <= 12 ? month.Value : now.Month;
        return Ok(await _supportService.GetMonthlySummaryAsync(y, m));
    }

    [HttpGet]
    public async Task<IActionResult> Settings()
    {
        var actor = await ResolveActorAsync();
        if (!actor.IsErpAdmin) return Forbid();
        return Ok(await _supportService.GetSettingsAsync());
    }

    [HttpPost]
    public async Task<IActionResult> Settings([FromBody] SupportSettingsVM settings)
    {
        var actor = await ResolveActorAsync();
        if (!actor.IsErpAdmin) return Forbid();
        if (settings == null) return BadRequest(new { success = false, message = "Invalid settings." });
        await _supportService.SaveSettingsAsync(settings, actor.IdentityKey, CurrentIp);
        return Ok(new { success = true, message = "Support settings saved." });
    }

    // =========================================================================
    // Helpers & Background Emails (GroupCC vs Individual)
    // =========================================================================
    private async Task<List<SupportAttachmentVM>> SaveUploadedFilesAsync(
        decimal ticketTC, decimal? messageTC, string ticketCode, List<IFormFile>? files,
        HashSet<string> allowedExts, long maxBytes, string uploadedBy)
    {
        var saved = new List<SupportAttachmentVM>();
        if (files == null || files.Count == 0) return saved;

        var safeFolder = Path.Combine(StorageRoot, SanitizeFolderName(ticketCode));
        Directory.CreateDirectory(safeFolder);

        foreach (var file in files)
        {
            if (file == null || file.Length <= 0 || file.Length > maxBytes) continue;
            var origName = Path.GetFileName(file.FileName);
            var ext = (Path.GetExtension(origName) ?? string.Empty).ToLowerInvariant();
            if (!allowedExts.Contains(ext)) continue;

            var storedName = $"{Guid.NewGuid():N}{ext}";
            var fullPath = Path.Combine(safeFolder, storedName);
            var storagePath = Path.Combine(SanitizeFolderName(ticketCode), storedName).Replace('\\', '/');

            await using (var fs = new FileStream(fullPath, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                await file.CopyToAsync(fs);

            saved.Add(new SupportAttachmentVM
            {
                TicketTC = ticketTC,
                MessageTC = messageTC,
                OriginalFileName = origName.Length > 260 ? origName.Substring(0, 260) : origName,
                StoredFileName = storedName,
                StoragePath = storagePath,
                ContentType = string.IsNullOrWhiteSpace(file.ContentType) ? "application/octet-stream" : file.ContentType,
                FileSizeBytes = file.Length,
                LUser = uploadedBy
            });
        }
        return saved;
    }

    private async Task SendRoutedTicketEmailAsync(SupportEmailRouting routing, SupportTicketVM ticket, List<SupportAttachmentVM> atts, long maxTotalBytes, string baseUrl)
    {
        try
        {
            using var scope = _scopeFactory.CreateScope();
            var emailService = scope.ServiceProvider.GetRequiredService<IEmailService>();
            var (attachFiles, overflowLinks) = PartitionAttachmentsForEmail(atts, maxTotalBytes, baseUrl);

            var sb = new StringBuilder();
            sb.Append($"<h3>New Support Ticket: {E(ticket.TicketCode)}</h3>");
            sb.Append($"<p><strong>Title:</strong> {E(ticket.Title)}<br/>");
            sb.Append($"<strong>User:</strong> {E(ticket.LUser)}<br/>");
            sb.Append($"<strong>Urgency:</strong> {E(ticket.UrgencyLabel)} ({E(ticket.Urgency)})<br/>");
            sb.Append($"<strong>Category:</strong> {E(ticket.Category)}<br/>");
            if (!string.IsNullOrWhiteSpace(ticket.RecordRef)) sb.Append($"<strong>Record Ref:</strong> {E(ticket.RecordRef)}<br/>");
            if (!string.IsNullOrWhiteSpace(ticket.PageName)) sb.Append($"<strong>Page:</strong> {E(ticket.PageName)}<br/>");
            if (!string.IsNullOrWhiteSpace(ticket.PageUrl)) sb.Append($"<strong>URL:</strong> {E(ticket.PageUrl)}<br/>");
            sb.Append("</p>");
            sb.Append($"<p><strong>Description:</strong><br/>{E(ticket.Description).Replace("\n", "<br/>")}</p>");
            if (overflowLinks.Count > 0)
            {
                sb.Append("<p><strong>Additional Files:</strong><ul>");
                foreach (var (n, u) in overflowLinks) sb.Append($"<li><a href=\"{E(u)}\">{E(n)}</a></li>");
                sb.Append("</ul></p>");
            }
            sb.Append($"<p><a href=\"{E($"{baseUrl}/Support/DevLogin")}\">Open Support Inbox</a></p>");

            var subject = $"[Support {ticket.TicketCode}] [{ticket.Urgency}] {ticket.Title}";
            if (routing.Mode == "Individual")
            {
                foreach (var addr in routing.To.Concat(routing.Cc).Distinct(StringComparer.OrdinalIgnoreCase))
                    await emailService.SendEmailWithAttachmentsAsync(new[] { addr }, subject, sb.ToString(), attachFiles);
            }
            else
            {
                await emailService.SendEmailWithAttachmentsAsync(routing.To, subject, sb.ToString(), attachFiles, routing.Cc);
            }
        }
        catch (Exception ex)
        {
            _logger.LogWarning(ex, "Background ticket email failed for {TicketCode}", ticket.TicketCode);
        }
    }

    private async Task SendReplyEmailAsync(SupportEmailRouting routing, SupportTicketVM ticket, SupportMessageVM msg, List<SupportAttachmentVM> atts, long maxTotalBytes, string baseUrl)
    {
        try
        {
            using var scope = _scopeFactory.CreateScope();
            var emailService = scope.ServiceProvider.GetRequiredService<IEmailService>();
            var (attachFiles, overflowLinks) = PartitionAttachmentsForEmail(atts, maxTotalBytes, baseUrl);
            var sb = new StringBuilder();
            sb.Append($"<h3>New Reply on {E(ticket.TicketCode)}</h3>");
            sb.Append($"<p><strong>From:</strong> {E(msg.LUser)} ({E(msg.SenderRole)})</p>");
            sb.Append($"<p>{E(msg.MessageText).Replace("\n", "<br/>")}</p>");
            if (overflowLinks.Count > 0)
            {
                sb.Append("<p><strong>Additional Files:</strong><ul>");
                foreach (var (n, u) in overflowLinks) sb.Append($"<li><a href=\"{E(u)}\">{E(n)}</a></li>");
                sb.Append("</ul></p>");
            }
            var subject = $"[Support {ticket.TicketCode}] New reply from {msg.LUser}";
            if (routing.Mode == "Individual")
            {
                foreach (var addr in routing.To.Concat(routing.Cc).Distinct(StringComparer.OrdinalIgnoreCase))
                    await emailService.SendEmailWithAttachmentsAsync(new[] { addr }, subject, sb.ToString(), attachFiles);
            }
            else
            {
                await emailService.SendEmailWithAttachmentsAsync(routing.To, subject, sb.ToString(), attachFiles, routing.Cc);
            }
        }
        catch (Exception ex) { _logger.LogWarning(ex, "Background reply email failed for {TicketCode}", ticket.TicketCode); }
    }

    private async Task SendResolvedEmailAsync(string userEmail, SupportTicketVM ticket, string baseUrl)
    {
        try
        {
            using var scope = _scopeFactory.CreateScope();
            var emailService = scope.ServiceProvider.GetRequiredService<IEmailService>();
            var sb = $"<h3>Your Support Ticket Is Solved: {E(ticket.TicketCode)}</h3>" +
                     $"<p><strong>Issue:</strong> {E(ticket.Title)}</p>" +
                     $"<p><strong>Resolution Note:</strong><br/>{E(ticket.ResolutionNote).Replace("\n", "<br/>")}</p>" +
                     $"<p><a href=\"{E($"{baseUrl}/Support/Index?ticketTC={ticket.TC:0}")}\">Confirm Resolved or Reopen</a></p>";
            await emailService.SendEmailWithAttachmentsAsync(new[] { userEmail }, $"[Solved] {ticket.TicketCode} - {ticket.Title}", sb);
        }
        catch (Exception ex) { _logger.LogWarning(ex, "Background resolved email failed for {TicketCode}", ticket.TicketCode); }
    }

    private async Task SendNeedsReassignmentEmailAsync(List<string> leadEmails, List<SupportTicketVM> tickets, string baseUrl)
    {
        try
        {
            using var scope = _scopeFactory.CreateScope();
            var emailService = scope.ServiceProvider.GetRequiredService<IEmailService>();
            var items = string.Join("", tickets.Select(t => $"<li><strong>{E(t.TicketCode)}</strong>: {E(t.Title)} ({E(t.Status)})</li>"));
            var sb = $"<h3>Tickets Need Reassignment</h3><p>A developer was deactivated. These open tickets have no remaining active assignee:</p><ul>{items}</ul><p><a href=\"{E($"{baseUrl}/Support/Index")}\">Open Support Center</a></p>";
            await emailService.SendEmailWithAttachmentsAsync(leadEmails, "[Support] Open tickets need reassignment", sb);
        }
        catch (Exception ex) { _logger.LogWarning(ex, "Background reassignment email failed."); }
    }

    private (List<(string FilePath, string DisplayName)> Attached, List<(string Name, string Url)> Overflow)
        PartitionAttachmentsForEmail(List<SupportAttachmentVM> atts, long maxTotalBytes, string baseUrl)
    {
        var attached = new List<(string, string)>();
        var overflow = new List<(string, string)>();
        long runningTotal = 0;
        foreach (var att in atts)
        {
            var fullPath = Path.Combine(StorageRoot, att.StoragePath);
            if (!System.IO.File.Exists(fullPath)) continue;
            if (runningTotal + att.FileSizeBytes <= maxTotalBytes) { attached.Add((fullPath, att.OriginalFileName)); runningTotal += att.FileSizeBytes; }
            else { overflow.Add((att.OriginalFileName, $"{baseUrl}/Support/Attachment/{att.TC:0}")); }
        }
        return (attached, overflow);
    }

    private static HashSet<string> ParseAllowedExtensions(string? raw) =>
        (raw ?? ".png,.jpg,.jpeg,.webp,.pdf,.xlsx,.xls,.docx,.doc,.txt")
            .Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
            .Select(e => e.StartsWith('.') ? e.ToLowerInvariant() : "." + e.ToLowerInvariant())
            .ToHashSet(StringComparer.OrdinalIgnoreCase);

    private static string SanitizeFolderName(string input)
    {
        var invalid = Path.GetInvalidFileNameChars();
        return new string((input ?? "unknown").Where(c => !invalid.Contains(c)).ToArray());
    }

    private static string E(string? value) => WebUtility.HtmlEncode(value ?? string.Empty);

    public class CreateTicketForm
    {
        public string? ClientRequestId { get; set; }
        public string Title { get; set; } = string.Empty;
        public string Description { get; set; } = string.Empty;
        public string? RecordRef { get; set; }
        public string? Category { get; set; }
        public string? Urgency { get; set; }
        public string? PageUrl { get; set; }
        public string? PageName { get; set; }
        public string? BrowserInfo { get; set; }
        public string? ErrorLogJson { get; set; }
        public List<IFormFile>? Files { get; set; }
    }

    public class SendMessageForm
    {
        public decimal TicketTC { get; set; }
        public string MessageText { get; set; } = string.Empty;
        public bool IsInternalNote { get; set; }
        public List<IFormFile>? Files { get; set; }
    }
}
