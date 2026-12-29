using System;
using System.Collections.Generic;
using System.Data;
using System.Linq;
using System.Threading.Tasks;
using Dapper;
using GCTL.Core.ViewModels.Notifications;
using Microsoft.Data.SqlClient;

namespace GCTL.Service.Notifications;

public class NotificationService : INotificationService
{
    private readonly IDbConnection _dbConnection;

    public NotificationService(IDbConnection dbConnection)
    {
        _dbConnection = dbConnection;
    }

    public async Task<SendNotificationResult> SendAsync(SendNotificationRequest request)
    {
        if (request == null || string.IsNullOrWhiteSpace(request.Title) || string.IsNullOrWhiteSpace(request.Message))
        {
            return new SendNotificationResult { Success = false, Message = "Title and Message are required." };
        }

        var uniqueKey = string.IsNullOrWhiteSpace(request.UniqueKey) ? null : request.UniqueKey.Trim();
        var targetType = NormalizeTargetType(request.TargetType);
        var notifType = NormalizeNotificationType(request.NotificationType);

        if (_dbConnection.State != ConnectionState.Open)
        {
            if (_dbConnection is System.Data.Common.DbConnection dbConn)
                await dbConn.OpenAsync();
            else
                _dbConnection.Open();
        }

        // Fast deduplication check for unique notifications
        if (uniqueKey != null)
        {
            const string dupSql = "SELECT TOP 1 NotificationId FROM dbo.Core_Notification WITH (NOLOCK) WHERE UniqueKey = @UniqueKey";
            var existingId = await _dbConnection.ExecuteScalarAsync<long?>(dupSql, new { UniqueKey = uniqueKey });
            if (existingId.HasValue)
            {
                return new SendNotificationResult
                {
                    Success = true,
                    WasDuplicate = true,
                    NotificationId = existingId.Value,
                    Message = $"A notification with Unique Key '{uniqueKey}' already exists (skipped)."
                };
            }
        }

        var recipients = await ResolveRecipientsAsync(targetType, request.TargetRole, request.TargetUsers);
        if (recipients.Count == 0)
        {
            return new SendNotificationResult { Success = false, Message = "No matching recipient users found." };
        }

        var targetValue = targetType switch
        {
            "All" => "ALL",
            "Role" => (request.TargetRole ?? string.Empty).Trim(),
            _ => string.Join(",", recipients)
        };
        if (targetValue.Length > 500) targetValue = targetValue.Substring(0, 500);

        using var tx = _dbConnection.BeginTransaction();
        try
        {
            const string insertNotifSql = @"
                INSERT INTO dbo.Core_Notification
                    (UniqueKey, Title, Message, NotificationType, LinkUrl, TargetType, TargetValue, CreatedBy, CreatedAt)
                VALUES
                    (@UniqueKey, @Title, @Message, @NotificationType, @LinkUrl, @TargetType, @TargetValue, @CreatedBy, GETDATE());
                SELECT CAST(SCOPE_IDENTITY() AS BIGINT);";

            var notificationId = await _dbConnection.ExecuteScalarAsync<long>(insertNotifSql, new
            {
                UniqueKey = uniqueKey,
                Title = request.Title.Trim(),
                Message = request.Message.Trim(),
                NotificationType = notifType,
                LinkUrl = string.IsNullOrWhiteSpace(request.LinkUrl) ? null : request.LinkUrl.Trim(),
                TargetType = targetType,
                TargetValue = targetValue,
                CreatedBy = string.IsNullOrWhiteSpace(request.CreatedBy) ? "System" : request.CreatedBy.Trim()
            }, tx);

            const string insertRecipSql = @"
                INSERT INTO dbo.Core_NotificationRecipient (NotificationId, Username, IsRead, DeliveredAt)
                VALUES (@NotificationId, @Username, 0, GETDATE());";

            var recipRows = recipients.Select(u => new { NotificationId = notificationId, Username = u }).ToList();
            await _dbConnection.ExecuteAsync(insertRecipSql, recipRows, tx);

            tx.Commit();

            var payload = new NotificationItemVM
            {
                NotificationId = notificationId,
                Title = request.Title.Trim(),
                Message = request.Message.Trim(),
                NotificationType = notifType,
                LinkUrl = string.IsNullOrWhiteSpace(request.LinkUrl) ? null : request.LinkUrl.Trim(),
                CreatedBy = string.IsNullOrWhiteSpace(request.CreatedBy) ? "System" : request.CreatedBy.Trim(),
                CreatedAt = DateTime.Now,
                IsRead = false
            };

            return new SendNotificationResult
            {
                Success = true,
                NotificationId = notificationId,
                RecipientCount = recipients.Count,
                Recipients = recipients,
                Message = $"Notification sent to {recipients.Count} user(s).",
                Payload = payload
            };
        }
        catch (SqlException ex) when (ex.Number == 2601 || ex.Number == 2627)
        {
            tx.Rollback();
            return new SendNotificationResult
            {
                Success = true,
                WasDuplicate = true,
                Message = $"A notification with Unique Key '{uniqueKey}' already exists (skipped)."
            };
        }
        catch
        {
            tx.Rollback();
            throw;
        }
    }

    public async Task<List<NotificationItemVM>> GetUserNotificationsAsync(string username, int top = 20)
    {
        if (string.IsNullOrWhiteSpace(username)) return new List<NotificationItemVM>();

        try
        {
            const string sql = @"
                SELECT TOP (@Top)
                    n.NotificationId,
                    n.Title,
                    n.Message,
                    n.NotificationType,
                    n.LinkUrl,
                    n.CreatedBy,
                    n.CreatedAt,
                    r.IsRead,
                    r.ReadAt
                FROM dbo.Core_NotificationRecipient r WITH (NOLOCK)
                INNER JOIN dbo.Core_Notification n WITH (NOLOCK) ON n.NotificationId = r.NotificationId
                WHERE r.Username = @Username
                ORDER BY r.IsRead ASC, n.CreatedAt DESC";

            var rows = await _dbConnection.QueryAsync<NotificationItemVM>(sql, new
            {
                Top = Math.Clamp(top, 1, 100),
                Username = username.Trim()
            });
            return rows.ToList();
        }
        catch (SqlException ex) when (ex.Number == 208)
        {
            return new List<NotificationItemVM>();
        }
    }

    public async Task<int> GetUnreadCountAsync(string username)
    {
        if (string.IsNullOrWhiteSpace(username)) return 0;

        try
        {
            const string sql = @"
                SELECT COUNT(1)
                FROM dbo.Core_NotificationRecipient WITH (NOLOCK)
                WHERE Username = @Username AND IsRead = 0";

            return await _dbConnection.ExecuteScalarAsync<int>(sql, new { Username = username.Trim() });
        }
        catch (SqlException ex) when (ex.Number == 208)
        {
            return 0;
        }
    }

    public async Task<bool> MarkAsReadAsync(long notificationId, string username)
    {
        if (string.IsNullOrWhiteSpace(username) || notificationId <= 0) return false;

        try
        {
            const string sql = @"
                UPDATE dbo.Core_NotificationRecipient
                SET IsRead = 1, ReadAt = GETDATE()
                WHERE NotificationId = @NotificationId AND Username = @Username AND IsRead = 0";

            var affected = await _dbConnection.ExecuteAsync(sql, new
            {
                NotificationId = notificationId,
                Username = username.Trim()
            });
            return affected > 0;
        }
        catch (SqlException ex) when (ex.Number == 208)
        {
            return false;
        }
    }

    public async Task<int> MarkAllAsReadAsync(string username)
    {
        if (string.IsNullOrWhiteSpace(username)) return 0;

        try
        {
            const string sql = @"
                UPDATE dbo.Core_NotificationRecipient
                SET IsRead = 1, ReadAt = GETDATE()
                WHERE Username = @Username AND IsRead = 0";

            return await _dbConnection.ExecuteAsync(sql, new { Username = username.Trim() });
        }
        catch (SqlException ex) when (ex.Number == 208)
        {
            return 0;
        }
    }

    public async Task<List<SentNotificationHistoryVM>> GetSentHistoryAsync(int top = 50)
    {
        try
        {
            const string sql = @"
                SELECT TOP (@Top)
                    n.NotificationId,
                    n.UniqueKey,
                    n.Title,
                    n.Message,
                    n.NotificationType,
                    n.TargetType,
                    n.TargetValue,
                    n.CreatedBy,
                    n.CreatedAt,
                    COUNT(r.RecipientId) AS TotalRecipients,
                    SUM(CASE WHEN r.IsRead = 1 THEN 1 ELSE 0 END) AS ReadCount
                FROM dbo.Core_Notification n WITH (NOLOCK)
                LEFT JOIN dbo.Core_NotificationRecipient r WITH (NOLOCK) ON r.NotificationId = n.NotificationId
                GROUP BY n.NotificationId, n.UniqueKey, n.Title, n.Message, n.NotificationType,
                         n.TargetType, n.TargetValue, n.CreatedBy, n.CreatedAt
                ORDER BY n.CreatedAt DESC";

            var rows = await _dbConnection.QueryAsync<SentNotificationHistoryVM>(sql, new { Top = Math.Clamp(top, 1, 200) });
            return rows.ToList();
        }
        catch (SqlException ex) when (ex.Number == 208)
        {
            return new List<SentNotificationHistoryVM>();
        }
    }

    public async Task<NotificationTargetOptionsVM> GetTargetOptionsAsync()
    {
        const string usersSql = @"
            SELECT DISTINCT Username AS Value,
                   CASE
                       WHEN NULLIF(LTRIM(RTRIM(ISNULL(FirstName, '') + ' ' + ISNULL(LastName, ''))), '') IS NOT NULL
                           THEN Username + ' - ' + LTRIM(RTRIM(ISNULL(FirstName, '') + ' ' + ISNULL(LastName, '')))
                       ELSE Username
                   END AS Text
            FROM dbo.Core_UserInfo WITH (NOLOCK)
            WHERE Username IS NOT NULL AND LTRIM(RTRIM(Username)) <> ''
            ORDER BY Username";

        const string rolesSql = @"
            SELECT DISTINCT AccessCode AS Value, AccessCode AS Text
            FROM dbo.Core_UserInfo WITH (NOLOCK)
            WHERE AccessCode IS NOT NULL AND LTRIM(RTRIM(AccessCode)) <> ''
            ORDER BY AccessCode";

        var users = (await _dbConnection.QueryAsync<NotificationOptionItem>(usersSql)).ToList();
        var roles = (await _dbConnection.QueryAsync<NotificationOptionItem>(rolesSql)).ToList();

        return new NotificationTargetOptionsVM { Users = users, Roles = roles };
    }

    public async Task<bool> IsAdminUserAsync(string username)
    {
        if (string.IsNullOrWhiteSpace(username)) return false;

        const string sql = @"
            SELECT TOP 1 CASE
                WHEN UPPER(LTRIM(RTRIM(ISNULL([Type], '')))) = 'ADMIN'
                  OR UPPER(LTRIM(RTRIM(ISNULL(UserType, '')))) = 'ADMIN'
                THEN 1 ELSE 0 END
            FROM dbo.Core_UserInfo WITH (NOLOCK)
            WHERE Username = @Username";

        var result = await _dbConnection.ExecuteScalarAsync<int?>(sql, new { Username = username.Trim() });
        return result == 1;
    }

    private async Task<List<string>> ResolveRecipientsAsync(string targetType, string? targetRole, List<string>? targetUsers)
    {
        if (targetType == "All")
        {
            const string sql = @"
                SELECT DISTINCT LTRIM(RTRIM(Username))
                FROM dbo.Core_UserInfo WITH (NOLOCK)
                WHERE Username IS NOT NULL AND LTRIM(RTRIM(Username)) <> ''";
            var rows = await _dbConnection.QueryAsync<string>(sql);
            return rows.Distinct(StringComparer.OrdinalIgnoreCase).ToList();
        }

        if (targetType == "Role")
        {
            if (string.IsNullOrWhiteSpace(targetRole)) return new List<string>();
            const string sql = @"
                SELECT DISTINCT LTRIM(RTRIM(Username))
                FROM dbo.Core_UserInfo WITH (NOLOCK)
                WHERE AccessCode = @AccessCode AND Username IS NOT NULL AND LTRIM(RTRIM(Username)) <> ''";
            var rows = await _dbConnection.QueryAsync<string>(sql, new { AccessCode = targetRole.Trim() });
            return rows.Distinct(StringComparer.OrdinalIgnoreCase).ToList();
        }

        return (targetUsers ?? new List<string>())
            .Where(u => !string.IsNullOrWhiteSpace(u))
            .Select(u => u.Trim())
            .Distinct(StringComparer.OrdinalIgnoreCase)
            .ToList();
    }

    private static string NormalizeTargetType(string? targetType)
    {
        if (string.Equals(targetType, "All", StringComparison.OrdinalIgnoreCase)) return "All";
        if (string.Equals(targetType, "Role", StringComparison.OrdinalIgnoreCase)) return "Role";
        return "User";
    }

    private static string NormalizeNotificationType(string? type)
    {
        if (string.Equals(type, "Success", StringComparison.OrdinalIgnoreCase)) return "Success";
        if (string.Equals(type, "Warning", StringComparison.OrdinalIgnoreCase)) return "Warning";
        if (string.Equals(type, "Error", StringComparison.OrdinalIgnoreCase)) return "Error";
        return "Info";
    }
}
