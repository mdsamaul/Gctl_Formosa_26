using System;
using System.Threading.Tasks;
using GCTL.Service.Support;
using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Authentication.Cookies;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.SignalR;

namespace GCTL.UI.Core.Hubs;

[Authorize(AuthenticationSchemes = "Cookies,SupportDevCookie")]
public class SupportChatHub : Hub
{
    public const string DevsGroup = "support:devs";
    public static string TicketPublicGroup(decimal ticketTC) => $"ticket:{ticketTC:0}";
    public static string TicketDevGroup(decimal ticketTC) => $"ticket:{ticketTC:0}:dev";
    public static string DevUserGroup(decimal developerTC) => $"dev:{developerTC:0}";

    private readonly ISupportService _supportService;

    public SupportChatHub(ISupportService supportService)
    {
        _supportService = supportService;
    }

    private async Task<(bool Ok, bool IsPrivileged, decimal DeveloperTC, string IdentityKey)> ResolveCallerAsync()
    {
        var http = Context.GetHttpContext();
        if (http == null) return (false, false, 0, string.Empty);

        // Prefer SupportDevCookie when both cookies exist in the same browser
        var devAuth = await http.AuthenticateAsync("SupportDevCookie");
        if (devAuth.Succeeded && devAuth.Principal != null)
        {
            var tcStr = devAuth.Principal.FindFirst("DeveloperTC")?.Value;
            var stampStr = devAuth.Principal.FindFirst("SecurityStamp")?.Value;
            var devUser = devAuth.Principal.FindFirst("DevUsername")?.Value ?? string.Empty;

            if (decimal.TryParse(tcStr, out var devTc) &&
                Guid.TryParse(stampStr, out var stamp) &&
                await _supportService.ValidateDeveloperStampAsync(devTc, stamp))
            {
                return (true, true, devTc, $"dev:{devUser}");
            }
            return (false, false, 0, string.Empty);
        }

        var erpAuth = await http.AuthenticateAsync(CookieAuthenticationDefaults.AuthenticationScheme);
        if (erpAuth.Succeeded && erpAuth.Principal?.Identity?.Name is { Length: > 0 } erpUser)
        {
            var isAdmin = await _supportService.IsErpAdminAsync(erpUser);
            return (true, isAdmin, 0, erpUser);
        }

        return (false, false, 0, string.Empty);
    }

    public override async Task OnConnectedAsync()
    {
        var caller = await ResolveCallerAsync();
        if (!caller.Ok)
        {
            Context.Abort();
            return;
        }

        if (caller.IsPrivileged)
        {
            await Groups.AddToGroupAsync(Context.ConnectionId, DevsGroup);
        }
        if (caller.DeveloperTC > 0)
        {
            await Groups.AddToGroupAsync(Context.ConnectionId, DevUserGroup(caller.DeveloperTC));
        }
        await base.OnConnectedAsync();
    }

    public async Task<bool> JoinTicket(decimal ticketTC)
    {
        if (ticketTC <= 0) return false;
        var caller = await ResolveCallerAsync();
        if (!caller.Ok)
        {
            Context.Abort();
            return false;
        }

        var ticket = await _supportService.GetTicketAsync(ticketTC);
        if (ticket == null) return false;

        if (!caller.IsPrivileged && !string.Equals(ticket.LUser, caller.IdentityKey, StringComparison.OrdinalIgnoreCase))
            return false;

        await Groups.AddToGroupAsync(Context.ConnectionId, TicketPublicGroup(ticketTC));
        if (caller.DeveloperTC > 0)
        {
            await Groups.AddToGroupAsync(Context.ConnectionId, TicketDevGroup(ticketTC));
        }
        return true;
    }

    public async Task LeaveTicket(decimal ticketTC)
    {
        if (ticketTC <= 0) return;
        await Groups.RemoveFromGroupAsync(Context.ConnectionId, TicketPublicGroup(ticketTC));
        await Groups.RemoveFromGroupAsync(Context.ConnectionId, TicketDevGroup(ticketTC));
    }

    public async Task NotifyTyping(decimal ticketTC)
    {
        if (ticketTC <= 0) return;
        var caller = await ResolveCallerAsync();
        if (!caller.Ok)
        {
            Context.Abort();
            return;
        }

        var ticket = await _supportService.GetTicketAsync(ticketTC);
        if (ticket == null) return;
        if (!caller.IsPrivileged && !string.Equals(ticket.LUser, caller.IdentityKey, StringComparison.OrdinalIgnoreCase))
            return;

        await Clients.OthersInGroup(TicketPublicGroup(ticketTC))
            .SendAsync("SupportTyping", new { ticketTC, username = caller.IdentityKey, isDev = caller.IsPrivileged });
    }
}
