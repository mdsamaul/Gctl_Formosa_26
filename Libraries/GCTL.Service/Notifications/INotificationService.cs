using System.Collections.Generic;
using System.Threading.Tasks;
using GCTL.Core.ViewModels.Notifications;

namespace GCTL.Service.Notifications;

public interface INotificationService
{
    Task<SendNotificationResult> SendAsync(SendNotificationRequest request);
    Task<List<NotificationItemVM>> GetUserNotificationsAsync(string username, int top = 20);
    Task<int> GetUnreadCountAsync(string username);
    Task<bool> MarkAsReadAsync(long notificationId, string username);
    Task<int> MarkAllAsReadAsync(string username);
    Task<List<SentNotificationHistoryVM>> GetSentHistoryAsync(int top = 50);
    Task<NotificationTargetOptionsVM> GetTargetOptionsAsync();
    Task<bool> IsAdminUserAsync(string username);
}
