using System;
using System.Collections.Generic;

namespace GCTL.Core.ViewModels.Notifications;

public class SendNotificationRequest
{
    public string? UniqueKey { get; set; }
    public string Title { get; set; } = string.Empty;
    public string Message { get; set; } = string.Empty;
    public string NotificationType { get; set; } = "Info"; // Info | Success | Warning | Error
    public string? LinkUrl { get; set; }
    public string TargetType { get; set; } = "User"; // All | Role | User
    public List<string> TargetUsers { get; set; } = new();
    public string? TargetRole { get; set; }
    public string? CreatedBy { get; set; }
}

public class SendNotificationResult
{
    public bool Success { get; set; }
    public bool WasDuplicate { get; set; }
    public long NotificationId { get; set; }
    public int RecipientCount { get; set; }
    public List<string> Recipients { get; set; } = new();
    public string Message { get; set; } = string.Empty;
    public NotificationItemVM? Payload { get; set; }
}

public class NotificationItemVM
{
    public long NotificationId { get; set; }
    public string Title { get; set; } = string.Empty;
    public string Message { get; set; } = string.Empty;
    public string NotificationType { get; set; } = "Info";
    public string? LinkUrl { get; set; }
    public string? CreatedBy { get; set; }
    public DateTime CreatedAt { get; set; }
    public bool IsRead { get; set; }
    public DateTime? ReadAt { get; set; }
}

public class SentNotificationHistoryVM
{
    public long NotificationId { get; set; }
    public string? UniqueKey { get; set; }
    public string Title { get; set; } = string.Empty;
    public string Message { get; set; } = string.Empty;
    public string NotificationType { get; set; } = "Info";
    public string TargetType { get; set; } = string.Empty;
    public string? TargetValue { get; set; }
    public string? CreatedBy { get; set; }
    public DateTime CreatedAt { get; set; }
    public int TotalRecipients { get; set; }
    public int ReadCount { get; set; }
}

public class NotificationTargetOptionsVM
{
    public List<NotificationOptionItem> Users { get; set; } = new();
    public List<NotificationOptionItem> Roles { get; set; } = new();
}

public class NotificationOptionItem
{
    public string Value { get; set; } = string.Empty;
    public string Text { get; set; } = string.Empty;
}
