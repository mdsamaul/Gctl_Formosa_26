using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using GCTL.Core.ViewModels.Menu;
using GCTL.Core.ViewModels.Notifications;
using GCTL.Service.Menu;
using GCTL.Service.Notifications;
using GCTL.UI.Core.Hubs;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.SignalR;

namespace GCTL.UI.Core.Controllers;

[Authorize]
public class NotificationController : BaseController
{
    private readonly INotificationService _notificationService;
    private readonly IHubContext<NotificationHub> _hubContext;
    private readonly IMenuService _menuService;

    public NotificationController(
        INotificationService notificationService,
        IHubContext<NotificationHub> hubContext,
        IMenuService menuService)
    {
        _notificationService = notificationService;
        _hubContext = hubContext;
        _menuService = menuService;
    }

    private string CurrentUsername => LoginInfo?.Username ?? User.Identity?.Name ?? string.Empty;

    private async Task<bool> IsAdminAsync()
    {
        if (string.IsNullOrWhiteSpace(CurrentUsername)) return false;
        return await _notificationService.IsAdminUserAsync(CurrentUsername);
    }

    // Admin Send Notification page (UserType == "Admin" only)
    [HttpGet]
    public async Task<IActionResult> Index()
    {
        if (!await IsAdminAsync())
        {
            TempData["PermissionDeniedMessage"] = "Only Admin users can access the Send Notification page.";
            return RedirectToAction("Index", "Dashboard");
        }

        ViewBag.TargetOptions = await _notificationService.GetTargetOptionsAsync();

        var menuTree = await _menuService.GetMenuTreeAsync() ?? new List<MenuDto>();
        var pageOptions = new List<NotificationOptionItem>();
        CollectPageOptions(menuTree, pageOptions);
        ViewBag.PageOptions = pageOptions
            .GroupBy(p => p.Value, StringComparer.OrdinalIgnoreCase)
            .Select(g => g.First())
            .OrderBy(p => p.Text)
            .ToList();

        return View();
    }

    private static void CollectPageOptions(IEnumerable<MenuDto> nodes, List<NotificationOptionItem> list)
    {
        if (nodes == null) return;
        foreach (var node in nodes)
        {
            if (node.Children != null && node.Children.Any())
            {
                CollectPageOptions(node.Children, list);
            }
            else if (!string.IsNullOrWhiteSpace(node.ControllerName))
            {
                var action = string.IsNullOrWhiteSpace(node.ViewName) ? "Index" : node.ViewName.Trim();
                var url = $"/{node.ControllerName.Trim()}/{action}";
                list.Add(new NotificationOptionItem
                {
                    Value = url,
                    Text = $"{node.Title} ({url})"
                });
            }
        }
    }

    [HttpGet]
    public async Task<IActionResult> IsAdmin()
    {
        return Ok(new { isAdmin = await IsAdminAsync() });
    }

    [HttpGet]
    public async Task<IActionResult> Mine(int top = 20)
    {
        var items = await _notificationService.GetUserNotificationsAsync(CurrentUsername, top);
        var unread = await _notificationService.GetUnreadCountAsync(CurrentUsername);
        return Ok(new { items, unreadCount = unread });
    }

    [HttpGet]
    public async Task<IActionResult> UnreadCount()
    {
        var unread = await _notificationService.GetUnreadCountAsync(CurrentUsername);
        return Ok(new { unreadCount = unread });
    }

    [HttpPost]
    public async Task<IActionResult> MarkRead(long id)
    {
        var updated = await _notificationService.MarkAsReadAsync(id, CurrentUsername);
        var unread = await _notificationService.GetUnreadCountAsync(CurrentUsername);
        return Ok(new { success = true, updated, unreadCount = unread });
    }

    [HttpPost]
    public async Task<IActionResult> MarkAllRead()
    {
        var count = await _notificationService.MarkAllAsReadAsync(CurrentUsername);
        return Ok(new { success = true, updatedCount = count, unreadCount = 0 });
    }

    [HttpGet]
    public async Task<IActionResult> SentHistory(int top = 50)
    {
        if (!await IsAdminAsync()) return Forbid();
        var history = await _notificationService.GetSentHistoryAsync(top);
        return Ok(history);
    }

    [HttpGet]
    public async Task<IActionResult> TargetOptions()
    {
        if (!await IsAdminAsync()) return Forbid();
        var options = await _notificationService.GetTargetOptionsAsync();
        return Ok(options);
    }

    [HttpPost]
    public async Task<IActionResult> Send([FromBody] SendNotificationRequest request)
    {
        if (!await IsAdminAsync())
            return StatusCode(403, new { success = false, message = "Only Admin users can send notifications." });

        if (request == null)
            return BadRequest(new { success = false, message = "Invalid notification request." });

        request.CreatedBy = CurrentUsername;

        try
        {
            var result = await _notificationService.SendAsync(request);

            // Real-time SignalR push to each recipient
            if (result.Success && !result.WasDuplicate && result.Payload != null)
            {
                foreach (var recipient in result.Recipients)
                {
                    await _hubContext.Clients
                        .Group(NotificationHub.UserGroup(recipient))
                        .SendAsync("ReceiveNotification", result.Payload);
                }
            }

            return Ok(result);
        }
        catch (Exception ex)
        {
            return StatusCode(500, new { success = false, message = ex.Message });
        }
    }
}
