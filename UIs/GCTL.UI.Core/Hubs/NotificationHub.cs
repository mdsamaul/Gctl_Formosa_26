using System.Threading.Tasks;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.SignalR;

namespace GCTL.UI.Core.Hubs;

[Authorize]
public class NotificationHub : Hub
{
    public static string UserGroup(string username) => $"user:{(username ?? string.Empty).Trim().ToLowerInvariant()}";

    public override async Task OnConnectedAsync()
    {
        var username = Context.User?.Identity?.Name;
        if (!string.IsNullOrWhiteSpace(username))
        {
            await Groups.AddToGroupAsync(Context.ConnectionId, UserGroup(username));
        }
        await base.OnConnectedAsync();
    }

    public override async Task OnDisconnectedAsync(System.Exception? exception)
    {
        var username = Context.User?.Identity?.Name;
        if (!string.IsNullOrWhiteSpace(username))
        {
            await Groups.RemoveFromGroupAsync(Context.ConnectionId, UserGroup(username));
        }
        await base.OnDisconnectedAsync(exception);
    }
}
