using System;
using System.Collections.Generic;
using System.Data;
using System.Linq;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using Dapper;
using GCTL.Core.ViewModels.Support;
using Microsoft.AspNetCore.Identity;
using Microsoft.Data.SqlClient;
using Microsoft.Extensions.Configuration;

namespace GCTL.Service.Support;

public class SupportService : ISupportService
{
    public const int MaxFailedLoginAttempts = 5;
    public const int LockoutMinutes = 15;

    private static readonly PasswordHasher<string> DevHasher = new();

    private static readonly HashSet<string> SensitiveQueryKeys = new(StringComparer.OrdinalIgnoreCase)
    {
        "token", "access_token", "id_token", "code", "password", "pwd",
        "key", "apikey", "api_key", "secret", "auth", "session", "sessionid", "sig", "signature"
    };

    private static readonly HashSet<string> AllowedStatuses = new(StringComparer.OrdinalIgnoreCase)
    {
        "Open", "In Progress", "Waiting", "Resolved", "Closed"
    };

    private readonly IDbConnection _dbConnection;
    private readonly IConfiguration _configuration;

    public SupportService(IDbConnection dbConnection, IConfiguration configuration)
    {
        _dbConnection = dbConnection;
        _configuration = configuration;
    }

    private async Task EnsureOpenAsync()
    {
        if (_dbConnection.State != ConnectionState.Open)
        {
            if (_dbConnection is System.Data.Common.DbConnection dbConn)
                await dbConn.OpenAsync();
            else
                _dbConnection.Open();
        }
    }

    public static string SanitizeUrl(string? rawUrl)
    {
        if (string.IsNullOrWhiteSpace(rawUrl)) return string.Empty;
        var trimmed = rawUrl.Trim();
        if (trimmed.Length > 500) trimmed = trimmed.Substring(0, 500);

        var qIdx = trimmed.IndexOf('?');
        if (qIdx < 0) return trimmed;

        var path = trimmed.Substring(0, qIdx);
        var query = trimmed.Substring(qIdx + 1);
        var kept = new List<string>();

        foreach (var part in query.Split('&', StringSplitOptions.RemoveEmptyEntries))
        {
            var eqIdx = part.IndexOf('=');
            var key = eqIdx >= 0 ? part.Substring(0, eqIdx) : part;
            kept.Add(SensitiveQueryKeys.Contains(key.Trim()) ? $"{key}=[REDACTED]" : part);
        }

        var result = kept.Count > 0 ? $"{path}?{string.Join('&', kept)}" : path;
        return result.Length > 500 ? result.Substring(0, 500) : result;
    }

    public async Task<SupportSettingsVM> GetSettingsAsync()
    {
        try
        {
            await EnsureOpenAsync();
            const string sql = @"
                SELECT TOP 1 TC, DeveloperEmails, MaxFileSizeMb, MaxEmailTotalMb,
                             AllowedExtensions, AutoEmailOnReply, EmailUserOnResolve,
                             UrgentReminderMinutes, AutoCloseDays,
                             ISNULL(NULLIF(EmailSendMode, ''), 'GroupCC') AS EmailSendMode,
                             LUser, ModifyDate
                FROM dbo.Core_SupportSettings WITH (NOLOCK)
                WHERE TC = 1";

            var row = await _dbConnection.QueryFirstOrDefaultAsync<SupportSettingsVM>(sql);
            if (row != null)
            {
                if (string.IsNullOrWhiteSpace(row.DeveloperEmails))
                {
                    row.DeveloperEmails = _configuration["SupportSettings:DeveloperEmails"] ?? string.Empty;
                }
                return row;
            }
        }
        catch (SqlException ex) when (ex.Number == 208 || ex.Number == 207)
        {
            // Table or EmailSendMode column not added yet
        }

        return new SupportSettingsVM
        {
            TC = 1,
            DeveloperEmails = _configuration["SupportSettings:DeveloperEmails"] ?? string.Empty,
            EmailSendMode = "GroupCC"
        };
    }

    public async Task<bool> SaveSettingsAsync(SupportSettingsVM settings, string username, string? ip)
    {
        await EnsureOpenAsync();
        var mode = string.Equals(settings.EmailSendMode, "Individual", StringComparison.OrdinalIgnoreCase)
            ? "Individual"
            : "GroupCC";

        const string sql = @"
            IF EXISTS (SELECT 1 FROM dbo.Core_SupportSettings WHERE TC = 1)
                UPDATE dbo.Core_SupportSettings
                SET DeveloperEmails = @DeveloperEmails,
                    MaxFileSizeMb = @MaxFileSizeMb,
                    MaxEmailTotalMb = @MaxEmailTotalMb,
                    AllowedExtensions = @AllowedExtensions,
                    AutoEmailOnReply = @AutoEmailOnReply,
                    EmailUserOnResolve = @EmailUserOnResolve,
                    UrgentReminderMinutes = @UrgentReminderMinutes,
                    AutoCloseDays = @AutoCloseDays,
                    EmailSendMode = @EmailSendMode,
                    LUser = @LUser,
                    LIP = @LIP,
                    ModifyDate = GETDATE()
                WHERE TC = 1;
            ELSE
                INSERT INTO dbo.Core_SupportSettings
                    (TC, DeveloperEmails, MaxFileSizeMb, MaxEmailTotalMb,
                     AllowedExtensions, AutoEmailOnReply, EmailUserOnResolve,
                     UrgentReminderMinutes, AutoCloseDays, EmailSendMode, LUser, LDate, LIP)
                VALUES
                    (1, @DeveloperEmails, @MaxFileSizeMb, @MaxEmailTotalMb,
                     @AllowedExtensions, @AutoEmailOnReply, @EmailUserOnResolve,
                     @UrgentReminderMinutes, @AutoCloseDays, @EmailSendMode, @LUser, GETDATE(), @LIP);";

        await _dbConnection.ExecuteAsync(sql, new
        {
            DeveloperEmails = (settings.DeveloperEmails ?? string.Empty).Trim(),
            MaxFileSizeMb = Math.Clamp(settings.MaxFileSizeMb, 1, 25),
            MaxEmailTotalMb = Math.Clamp(settings.MaxEmailTotalMb, 1, 20),
            AllowedExtensions = string.IsNullOrWhiteSpace(settings.AllowedExtensions)
                ? ".png,.jpg,.jpeg,.webp,.pdf,.xlsx,.xls,.docx,.doc,.txt"
                : settings.AllowedExtensions.Trim(),
            settings.AutoEmailOnReply,
            settings.EmailUserOnResolve,
            UrgentReminderMinutes = Math.Clamp(settings.UrgentReminderMinutes, 10, 1440),
            AutoCloseDays = Math.Clamp(settings.AutoCloseDays, 1, 90),
            EmailSendMode = mode,
            LUser = username,
            LIP = ip
        });

        return true;
    }

    // Strictly checks ERP Admin status from Core_UserInfo — NEVER matches by developer username!
    public async Task<bool> IsErpAdminAsync(string username)
    {
        if (string.IsNullOrWhiteSpace(username) || username.StartsWith("dev:", StringComparison.OrdinalIgnoreCase))
            return false;

        await EnsureOpenAsync();
        const string sql = @"
            SELECT TOP 1 CASE
                WHEN UPPER(LTRIM(RTRIM(ISNULL([Type], '')))) = 'ADMIN'
                  OR UPPER(LTRIM(RTRIM(ISNULL(UserType, '')))) = 'ADMIN'
                THEN 1 ELSE 0 END
            FROM dbo.Core_UserInfo WITH (NOLOCK)
            WHERE Username = @Username";

        var isAdmin = await _dbConnection.ExecuteScalarAsync<int?>(sql, new { Username = username.Trim() });
        return isAdmin == 1;
    }

    public async Task<List<string>> GetErpAdminUsernamesAsync()
    {
        await EnsureOpenAsync();
        const string sql = @"
            SELECT DISTINCT LTRIM(RTRIM(Username))
            FROM dbo.Core_UserInfo WITH (NOLOCK)
            WHERE UPPER(LTRIM(RTRIM(ISNULL([Type], '')))) = 'ADMIN'
               OR UPPER(LTRIM(RTRIM(ISNULL(UserType, '')))) = 'ADMIN'";
        return (await _dbConnection.QueryAsync<string>(sql)).Where(x => !string.IsNullOrWhiteSpace(x)).ToList();
    }

    public async Task<string?> GetUserEmailAsync(string username)
    {
        if (string.IsNullOrWhiteSpace(username) || username.StartsWith("dev:", StringComparison.OrdinalIgnoreCase))
            return null;

        await EnsureOpenAsync();
        const string sql = @"
            SELECT TOP 1 NULLIF(LTRIM(RTRIM(COALESCE(NULLIF(OffEmail, ''), PerEmail, ''))), '')
            FROM dbo.Core_UserInfo WITH (NOLOCK)
            WHERE Username = @Username";
        return await _dbConnection.ExecuteScalarAsync<string?>(sql, new { Username = username.Trim() });
    }

    // =========================================================================
    // Standalone Support Developer Table (No Delete / Soft-Deactivate Only)
    // =========================================================================
    public async Task<List<SupportDeveloperVM>> GetDevelopersAsync(bool activeOnly = false)
    {
        try
        {
            await EnsureOpenAsync();
            const string sql = @"
                SELECT TC, DevUsername, FullName, Email, SecurityStamp, FailedLoginCount, LockoutUntil,
                       IsLead, IsActive, ReceiveEmail, LastLoginAt, LUser, LDate, ModifyDate
                FROM dbo.Core_SupportDeveloper WITH (NOLOCK)
                WHERE (@ActiveOnly = 0 OR IsActive = 1)
                ORDER BY IsActive DESC, IsLead DESC, FullName ASC";

            return (await _dbConnection.QueryAsync<SupportDeveloperVM>(sql, new { ActiveOnly = activeOnly ? 1 : 0 })).ToList();
        }
        catch (SqlException ex) when (ex.Number == 208)
        {
            return new List<SupportDeveloperVM>();
        }
    }

    public async Task<SupportDeveloperVM?> GetDeveloperByTCAsync(decimal developerTC)
    {
        if (developerTC <= 0) return null;
        try
        {
            await EnsureOpenAsync();
            const string sql = @"
                SELECT TOP 1 TC, DevUsername, FullName, Email, SecurityStamp, FailedLoginCount, LockoutUntil,
                             IsLead, IsActive, ReceiveEmail, LastLoginAt, LUser, LDate, ModifyDate
                FROM dbo.Core_SupportDeveloper WITH (NOLOCK)
                WHERE TC = @TC";
            return await _dbConnection.QueryFirstOrDefaultAsync<SupportDeveloperVM>(sql, new { TC = developerTC });
        }
        catch (SqlException ex) when (ex.Number == 208)
        {
            return null;
        }
    }

    public async Task<bool> ValidateDeveloperStampAsync(decimal developerTC, Guid securityStamp)
    {
        if (developerTC <= 0 || securityStamp == Guid.Empty) return false;
        try
        {
            await EnsureOpenAsync();
            const string sql = @"
                SELECT TOP 1 1
                FROM dbo.Core_SupportDeveloper WITH (NOLOCK)
                WHERE TC = @TC AND IsActive = 1 AND SecurityStamp = @Stamp";
            var ok = await _dbConnection.ExecuteScalarAsync<int?>(sql, new { TC = developerTC, Stamp = securityStamp });
            return ok == 1;
        }
        catch (SqlException ex) when (ex.Number == 208)
        {
            return false;
        }
    }

    public async Task<SupportDevAuthResult> AuthenticateDeveloperAsync(string devUsername, string password)
    {
        if (string.IsNullOrWhiteSpace(devUsername) || string.IsNullOrWhiteSpace(password))
            return new SupportDevAuthResult { Success = false, ErrorMessage = "Username and password are required." };

        var cleanUser = devUsername.Trim();
        await EnsureOpenAsync();

        const string sql = @"
            SELECT TOP 1 TC, DevUsername, FullName, Email, PasswordHash, SecurityStamp,
                         FailedLoginCount, LockoutUntil, IsLead, IsActive, ReceiveEmail
            FROM dbo.Core_SupportDeveloper
            WHERE DevUsername = @DevUsername";

        var dev = await _dbConnection.QueryFirstOrDefaultAsync<dynamic>(sql, new { DevUsername = cleanUser });
        if (dev == null)
            return new SupportDevAuthResult { Success = false, ErrorMessage = "Invalid developer username or password." };

        decimal tc = dev.TC;
        bool isActive = dev.IsActive;
        if (!isActive)
            return new SupportDevAuthResult { Success = false, ErrorMessage = "This developer account has been deactivated." };

        DateTime? lockoutUntil = dev.LockoutUntil;
        if (lockoutUntil.HasValue && lockoutUntil.Value > DateTime.Now)
        {
            var mins = Math.Max(1, (int)Math.Ceiling((lockoutUntil.Value - DateTime.Now).TotalMinutes));
            return new SupportDevAuthResult { Success = false, ErrorMessage = $"Account temporarily locked. Try again in {mins} minute(s)." };
        }

        string hash = dev.PasswordHash;
        var verify = DevHasher.VerifyHashedPassword(cleanUser, hash, password);
        if (verify == PasswordVerificationResult.Failed)
        {
            int fails = (int)(dev.FailedLoginCount ?? 0) + 1;
            DateTime? lockUntil = fails >= MaxFailedLoginAttempts ? DateTime.Now.AddMinutes(LockoutMinutes) : null;

            const string failSql = @"
                UPDATE dbo.Core_SupportDeveloper
                SET FailedLoginCount = @Fails,
                    LockoutUntil = @LockUntil,
                    ModifyDate = GETDATE()
                WHERE TC = @TC";
            await _dbConnection.ExecuteAsync(failSql, new { TC = tc, Fails = fails, LockUntil = lockUntil });

            if (lockUntil.HasValue)
                return new SupportDevAuthResult { Success = false, ErrorMessage = $"Too many failed attempts. Account locked for {LockoutMinutes} minutes." };

            return new SupportDevAuthResult { Success = false, ErrorMessage = "Invalid developer username or password." };
        }

        // Success: reset failure count & update LastLoginAt
        const string okSql = @"
            UPDATE dbo.Core_SupportDeveloper
            SET FailedLoginCount = 0,
                LockoutUntil = NULL,
                LastLoginAt = GETDATE()
            WHERE TC = @TC";
        await _dbConnection.ExecuteAsync(okSql, new { TC = tc });

        return new SupportDevAuthResult
        {
            Success = true,
            Developer = new SupportDeveloperVM
            {
                TC = tc,
                DevUsername = dev.DevUsername,
                FullName = dev.FullName,
                Email = dev.Email,
                SecurityStamp = dev.SecurityStamp,
                IsLead = dev.IsLead,
                IsActive = dev.IsActive,
                ReceiveEmail = dev.ReceiveEmail
            }
        };
    }

    public async Task<(bool Success, string Message, SupportDeveloperVM? Developer)> SaveDeveloperAsync(
        SaveSupportDeveloperRequest request, string actorUsername, string? ip)
    {
        if (request == null || string.IsNullOrWhiteSpace(request.FullName) || string.IsNullOrWhiteSpace(request.Email))
            return (false, "Full Name and Email are required.", null);

        await EnsureOpenAsync();

        if (!request.TC.HasValue || request.TC.Value <= 0)
        {
            var cleanUser = (request.DevUsername ?? string.Empty).Trim();
            if (string.IsNullOrWhiteSpace(cleanUser) || cleanUser.Contains(':'))
                return (false, "Valid DevUsername (without ':') is required.", null);
            if (string.IsNullOrWhiteSpace(request.Password) || request.Password.Length < 6)
                return (false, "Password must be at least 6 characters.", null);

            var exists = await _dbConnection.ExecuteScalarAsync<int>(
                "SELECT COUNT(1) FROM dbo.Core_SupportDeveloper WHERE DevUsername = @U", new { U = cleanUser });
            if (exists > 0)
                return (false, $"Developer username '{cleanUser}' already exists.", null);

            var hash = DevHasher.HashPassword(cleanUser, request.Password);
            var stamp = Guid.NewGuid();

            const string insertSql = @"
                INSERT INTO dbo.Core_SupportDeveloper
                    (DevUsername, FullName, Email, PasswordHash, SecurityStamp,
                     IsLead, IsActive, ReceiveEmail, LUser, LDate, LIP)
                VALUES
                    (@DevUsername, @FullName, @Email, @PasswordHash, @SecurityStamp,
                     @IsLead, @IsActive, @ReceiveEmail, @LUser, GETDATE(), @LIP);
                SELECT CAST(SCOPE_IDENTITY() AS DECIMAL(18,0));";

            var tc = await _dbConnection.ExecuteScalarAsync<decimal>(insertSql, new
            {
                DevUsername = cleanUser,
                FullName = request.FullName.Trim(),
                Email = request.Email.Trim(),
                PasswordHash = hash,
                SecurityStamp = stamp,
                request.IsLead,
                request.IsActive,
                request.ReceiveEmail,
                LUser = actorUsername,
                LIP = ip
            });

            return (true, $"Developer '{cleanUser}' created.", await GetDeveloperByTCAsync(tc));
        }

        // Update existing developer — rotate SecurityStamp if deactivated so cookie dies immediately
        const string updateSql = @"
            UPDATE dbo.Core_SupportDeveloper
            SET FullName = @FullName,
                Email = @Email,
                IsLead = @IsLead,
                IsActive = @IsActive,
                ReceiveEmail = @ReceiveEmail,
                SecurityStamp = CASE WHEN @IsActive = 0 THEN NEWID() ELSE SecurityStamp END,
                ModifyDate = GETDATE(),
                LIP = @LIP
            WHERE TC = @TC";

        await _dbConnection.ExecuteAsync(updateSql, new
        {
            TC = request.TC.Value,
            FullName = request.FullName.Trim(),
            Email = request.Email.Trim(),
            request.IsLead,
            request.IsActive,
            request.ReceiveEmail,
            LIP = ip
        });

        return (true, "Developer updated.", await GetDeveloperByTCAsync(request.TC.Value));
    }

    public async Task<(bool Success, string Message, List<SupportTicketVM> AffectedTickets)> SetDeveloperActiveAsync(
        decimal developerTC, bool isActive, string actorUsername, string? ip)
    {
        await EnsureOpenAsync();

        // Rotate SecurityStamp on deactivation so active cookies & hubs fail immediately
        const string sql = @"
            UPDATE dbo.Core_SupportDeveloper
            SET IsActive = @IsActive,
                SecurityStamp = CASE WHEN @IsActive = 0 THEN NEWID() ELSE SecurityStamp END,
                FailedLoginCount = CASE WHEN @IsActive = 1 THEN 0 ELSE FailedLoginCount END,
                LockoutUntil = CASE WHEN @IsActive = 1 THEN NULL ELSE LockoutUntil END,
                ModifyDate = GETDATE(),
                LIP = @LIP
            WHERE TC = @TC";

        var affected = await _dbConnection.ExecuteAsync(sql, new { TC = developerTC, IsActive = isActive, LIP = ip });
        if (affected == 0)
            return (false, "Developer not found.", new List<SupportTicketVM>());

        var affectedTickets = new List<SupportTicketVM>();
        if (!isActive)
        {
            // Find open tickets where this deactivated dev was the ONLY active assignee
            const string orphanSql = @"
                SELECT t.TC, t.TicketCode, t.Title, t.Urgency, t.Status, t.LUser
                FROM dbo.Core_SupportTicket t WITH (NOLOCK)
                INNER JOIN dbo.Core_SupportTicketDeveloper td WITH (NOLOCK) ON td.TicketTC = t.TC
                WHERE td.DeveloperTC = @DevTC
                  AND t.Status IN ('Open','In Progress','Waiting')
                  AND NOT EXISTS (
                      SELECT 1
                      FROM dbo.Core_SupportTicketDeveloper td2 WITH (NOLOCK)
                      INNER JOIN dbo.Core_SupportDeveloper d2 WITH (NOLOCK) ON d2.TC = td2.DeveloperTC
                      WHERE td2.TicketTC = t.TC AND d2.IsActive = 1
                  )";
            affectedTickets = (await _dbConnection.QueryAsync<SupportTicketVM>(orphanSql, new { DevTC = developerTC })).ToList();
        }

        return (true, isActive ? "Developer activated." : "Developer deactivated (sessions revoked, history preserved).", affectedTickets);
    }

    public async Task<(bool Success, string Message)> ResetDeveloperPasswordAsync(
        decimal developerTC, string newPassword, string actorUsername, string? ip)
    {
        if (string.IsNullOrWhiteSpace(newPassword) || newPassword.Length < 6)
            return (false, "New password must be at least 6 characters.");

        var dev = await GetDeveloperByTCAsync(developerTC);
        if (dev == null) return (false, "Developer not found.");

        var hash = DevHasher.HashPassword(dev.DevUsername, newPassword);
        const string sql = @"
            UPDATE dbo.Core_SupportDeveloper
            SET PasswordHash = @Hash,
                SecurityStamp = NEWID(),
                FailedLoginCount = 0,
                LockoutUntil = NULL,
                ModifyDate = GETDATE(),
                LIP = @LIP
            WHERE TC = @TC";

        await _dbConnection.ExecuteAsync(sql, new { TC = developerTC, Hash = hash, LIP = ip });
        return (true, $"Password reset for '{dev.DevUsername}'. Active sessions have been signed out.");
    }

    // =========================================================================
    // Multi-Developer Assignments & Email Routing (IsLead + GroupCC/Individual)
    // =========================================================================
    public async Task<bool> SetTicketDevelopersAsync(decimal ticketTC, List<decimal> developerTCs, string actorUsername)
    {
        await EnsureOpenAsync();
        const string delSql = "DELETE FROM dbo.Core_SupportTicketDeveloper WHERE TicketTC = @TicketTC";
        await _dbConnection.ExecuteAsync(delSql, new { TicketTC = ticketTC });

        var distinct = (developerTCs ?? new List<decimal>()).Where(x => x > 0).Distinct().ToList();
        if (distinct.Count > 0)
        {
            const string insSql = @"
                INSERT INTO dbo.Core_SupportTicketDeveloper (TicketTC, DeveloperTC, AssignedBy, AssignedAt)
                SELECT @TicketTC, TC, @AssignedBy, GETDATE()
                FROM dbo.Core_SupportDeveloper
                WHERE TC = @DevTC AND IsActive = 1";
            foreach (var devTC in distinct)
            {
                await _dbConnection.ExecuteAsync(insSql, new { TicketTC = ticketTC, DevTC = devTC, AssignedBy = actorUsername });
            }
        }

        await _dbConnection.ExecuteAsync(
            "UPDATE dbo.Core_SupportTicket SET ModifyDate = GETDATE() WHERE TC = @TicketTC",
            new { TicketTC = ticketTC });
        return true;
    }

    public async Task<bool> ClaimTicketAsync(decimal ticketTC, decimal developerTC, string actorUsername)
    {
        await EnsureOpenAsync();
        const string sql = @"
            IF NOT EXISTS (SELECT 1 FROM dbo.Core_SupportTicketDeveloper WHERE TicketTC = @TicketTC AND DeveloperTC = @DevTC)
                INSERT INTO dbo.Core_SupportTicketDeveloper (TicketTC, DeveloperTC, AssignedBy, AssignedAt)
                VALUES (@TicketTC, @DevTC, @AssignedBy, GETDATE());

            UPDATE dbo.Core_SupportTicket
            SET Status = CASE WHEN Status = 'Open' THEN 'In Progress' ELSE Status END,
                ModifyDate = GETDATE()
            WHERE TC = @TicketTC;";
        await _dbConnection.ExecuteAsync(sql, new { TicketTC = ticketTC, DevTC = developerTC, AssignedBy = actorUsername });
        return true;
    }

    public async Task<List<SupportDeveloperSummaryVM>> GetTicketDevelopersAsync(decimal ticketTC)
    {
        try
        {
            await EnsureOpenAsync();
            const string sql = @"
                SELECT d.TC, d.DevUsername, d.FullName, d.Email, d.IsLead, d.IsActive
                FROM dbo.Core_SupportTicketDeveloper td WITH (NOLOCK)
                INNER JOIN dbo.Core_SupportDeveloper d WITH (NOLOCK) ON d.TC = td.DeveloperTC
                WHERE td.TicketTC = @TicketTC
                ORDER BY d.IsActive DESC, d.IsLead DESC, d.FullName ASC";
            return (await _dbConnection.QueryAsync<SupportDeveloperSummaryVM>(sql, new { TicketTC = ticketTC })).ToList();
        }
        catch (SqlException ex) when (ex.Number == 208)
        {
            return new List<SupportDeveloperSummaryVM>();
        }
    }

    public async Task<SupportEmailRouting> GetNewTicketEmailRoutingAsync()
    {
        var settings = await GetSettingsAsync();
        var devs = await GetDevelopersAsync(activeOnly: true);
        var emailDevs = devs.Where(d => d.ReceiveEmail && !string.IsNullOrWhiteSpace(d.Email) && d.Email.Contains('@')).ToList();

        var to = emailDevs.Where(d => d.IsLead).Select(d => d.Email.Trim()).Distinct(StringComparer.OrdinalIgnoreCase).ToList();
        var cc = emailDevs.Where(d => !d.IsLead).Select(d => d.Email.Trim()).Distinct(StringComparer.OrdinalIgnoreCase).ToList();

        // Fallback emails from Core_SupportSettings.DeveloperEmails
        var fallback = (settings.DeveloperEmails ?? string.Empty)
            .Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
            .Where(e => e.Contains('@'))
            .Distinct(StringComparer.OrdinalIgnoreCase)
            .ToList();

        if (to.Count == 0 && cc.Count == 0)
        {
            to = fallback;
        }
        else if (to.Count == 0)
        {
            to = cc;
            cc = new List<string>();
        }

        return new SupportEmailRouting
        {
            To = to,
            Cc = cc,
            Mode = string.Equals(settings.EmailSendMode, "Individual", StringComparison.OrdinalIgnoreCase) ? "Individual" : "GroupCC"
        };
    }

    public async Task<SupportEmailRouting> GetEscalationEmailRoutingAsync(decimal ticketTC)
    {
        // Escalation alerts Lead(s) + all other active ReceiveEmail developers
        return await GetNewTicketEmailRoutingAsync();
    }

    public async Task<List<string>> GetLeadDeveloperEmailsAsync()
    {
        var devs = await GetDevelopersAsync(activeOnly: true);
        var leads = devs
            .Where(d => d.IsLead && d.ReceiveEmail && !string.IsNullOrWhiteSpace(d.Email) && d.Email.Contains('@'))
            .Select(d => d.Email.Trim())
            .Distinct(StringComparer.OrdinalIgnoreCase)
            .ToList();

        if (leads.Count > 0) return leads;

        var routing = await GetNewTicketEmailRoutingAsync();
        return routing.To.Concat(routing.Cc).Distinct(StringComparer.OrdinalIgnoreCase).ToList();
    }

    // =========================================================================
    // Tickets, Messages, Attachments (strictly isolated internal notes)
    // =========================================================================
    public async Task<SupportTicketCreateResult> CreateTicketAsync(SupportTicketCreateRequest request)
    {
        if (request == null || string.IsNullOrWhiteSpace(request.Title) || string.IsNullOrWhiteSpace(request.Description))
            return new SupportTicketCreateResult { Success = false, Message = "Title and Description are required." };

        await EnsureOpenAsync();

        if (request.ClientRequestId.HasValue)
        {
            const string existSql = @"
                SELECT TOP 1 TC, TicketCode, Title, Description, RecordRef, Category, Urgency, Status,
                             PageUrl, PageName, BrowserInfo, ErrorLogJson, AssignedTo, ResolutionNote,
                             ResolvedBy, ResolvedAt, ClosedAt, LastMessageAt, CompanyCode, LUser, LDate, ModifyDate
                FROM dbo.Core_SupportTicket WITH (NOLOCK)
                WHERE LUser = @LUser AND ClientRequestId = @ClientRequestId";

            var existing = await _dbConnection.QueryFirstOrDefaultAsync<SupportTicketVM>(existSql, new
            {
                LUser = request.LUser.Trim(),
                ClientRequestId = request.ClientRequestId.Value
            });

            if (existing != null)
                return new SupportTicketCreateResult { Success = true, WasDuplicate = true, Message = $"Ticket {existing.TicketCode} already created.", Ticket = existing };
        }

        var urgency = NormalizeUrgency(request.Urgency);
        var category = string.IsNullOrWhiteSpace(request.Category) ? "Bug" : request.Category.Trim();
        var sanitizedUrl = SanitizeUrl(request.PageUrl);
        var sanitizedErrors = SanitizeErrorLogJson(request.ErrorLogJson);

        try
        {
            var nextNum = await _dbConnection.ExecuteScalarAsync<int>("SELECT NEXT VALUE FOR dbo.Seq_SupportTicketNo");
            var ticketCode = $"SUP-{DateTime.Now.Year}-{nextNum:D4}";

            const string insertSql = @"
                INSERT INTO dbo.Core_SupportTicket
                    (TicketCode, ClientRequestId, Title, Description, RecordRef, Category, Urgency, Status,
                     PageUrl, PageName, BrowserInfo, ErrorLogJson, LastMessageAt,
                     CompanyCode, LUser, LDate, LIP, LMAC)
                VALUES
                    (@TicketCode, @ClientRequestId, @Title, @Description, @RecordRef, @Category, @Urgency, 'Open',
                     @PageUrl, @PageName, @BrowserInfo, @ErrorLogJson, GETDATE(),
                     @CompanyCode, @LUser, GETDATE(), @LIP, @LMAC);
                SELECT CAST(SCOPE_IDENTITY() AS DECIMAL(18,0));";

            var tc = await _dbConnection.ExecuteScalarAsync<decimal>(insertSql, new
            {
                TicketCode = ticketCode,
                request.ClientRequestId,
                Title = request.Title.Trim(),
                Description = request.Description.Trim(),
                RecordRef = string.IsNullOrWhiteSpace(request.RecordRef) ? null : request.RecordRef.Trim(),
                Category = category,
                Urgency = urgency,
                PageUrl = string.IsNullOrEmpty(sanitizedUrl) ? null : sanitizedUrl,
                PageName = string.IsNullOrWhiteSpace(request.PageName) ? null : request.PageName.Trim(),
                BrowserInfo = string.IsNullOrWhiteSpace(request.BrowserInfo) ? null : request.BrowserInfo.Trim(),
                ErrorLogJson = string.IsNullOrEmpty(sanitizedErrors) ? null : sanitizedErrors,
                CompanyCode = string.IsNullOrWhiteSpace(request.CompanyCode) ? null : request.CompanyCode.Trim(),
                LUser = request.LUser.Trim(),
                LIP = request.LIP,
                LMAC = request.LMAC
            });

            var ticket = await GetTicketAsync(tc);
            return new SupportTicketCreateResult { Success = true, Message = $"Support ticket {ticketCode} submitted.", Ticket = ticket };
        }
        catch (SqlException ex) when (ex.Number == 2601 || ex.Number == 2627)
        {
            if (request.ClientRequestId.HasValue)
            {
                const string existSql = @"
                    SELECT TOP 1 TC, TicketCode, Title, Description, RecordRef, Category, Urgency, Status,
                                 PageUrl, PageName, BrowserInfo, ErrorLogJson, AssignedTo, ResolutionNote,
                                 ResolvedBy, ResolvedAt, ClosedAt, LastMessageAt, CompanyCode, LUser, LDate, ModifyDate
                    FROM dbo.Core_SupportTicket WITH (NOLOCK)
                    WHERE LUser = @LUser AND ClientRequestId = @ClientRequestId";
                var existing = await _dbConnection.QueryFirstOrDefaultAsync<SupportTicketVM>(existSql, new
                {
                    LUser = request.LUser.Trim(),
                    ClientRequestId = request.ClientRequestId.Value
                });
                if (existing != null)
                    return new SupportTicketCreateResult { Success = true, WasDuplicate = true, Message = $"Ticket {existing.TicketCode} already created.", Ticket = existing };
            }
            throw;
        }
    }

    public async Task SaveAttachmentsAsync(List<SupportAttachmentVM> attachments)
    {
        if (attachments == null || attachments.Count == 0) return;
        await EnsureOpenAsync();

        const string sql = @"
            INSERT INTO dbo.Core_SupportAttachment
                (TicketTC, MessageTC, OriginalFileName, StoredFileName, StoragePath, ContentType, FileSizeBytes, LUser, LDate)
            VALUES
                (@TicketTC, @MessageTC, @OriginalFileName, @StoredFileName, @StoragePath, @ContentType, @FileSizeBytes, @LUser, GETDATE());
            SELECT CAST(SCOPE_IDENTITY() AS DECIMAL(18,0));";

        foreach (var att in attachments)
            att.TC = await _dbConnection.ExecuteScalarAsync<decimal>(sql, att);
    }

    public async Task<SupportTicketVM?> GetTicketAsync(decimal ticketTC)
    {
        await EnsureOpenAsync();
        const string sql = @"
            SELECT TOP 1 TC, TicketCode, Title, Description, RecordRef, Category, Urgency, Status,
                         PageUrl, PageName, BrowserInfo, ErrorLogJson, AssignedTo, ResolutionNote,
                         ResolvedBy, ResolvedAt, ClosedAt, LastMessageAt, CompanyCode, LUser, LDate, ModifyDate
            FROM dbo.Core_SupportTicket WITH (NOLOCK)
            WHERE TC = @TC";

        var ticket = await _dbConnection.QueryFirstOrDefaultAsync<SupportTicketVM>(sql, new { TC = ticketTC });
        if (ticket != null)
        {
            ticket.AssignedDevelopers = await GetTicketDevelopersAsync(ticketTC);
            ticket.NeedsReassignment = ticket.Status is "Open" or "In Progress" or "Waiting"
                && ticket.AssignedDevelopers.Count > 0
                && !ticket.AssignedDevelopers.Any(d => d.IsActive);
        }
        return ticket;
    }

    public async Task<SupportAttachmentVM?> GetAttachmentAsync(decimal attachmentTC)
    {
        await EnsureOpenAsync();
        const string sql = @"
            SELECT TOP 1 a.TC, a.TicketTC, a.MessageTC, a.OriginalFileName, a.StoredFileName,
                         a.StoragePath, a.ContentType, a.FileSizeBytes, a.LUser, a.LDate,
                         ISNULL(m.IsInternalNote, 0) AS IsInternalNote
            FROM dbo.Core_SupportAttachment a WITH (NOLOCK)
            LEFT JOIN dbo.Core_SupportMessage m WITH (NOLOCK) ON m.TC = a.MessageTC
            WHERE a.TC = @TC";

        return await _dbConnection.QueryFirstOrDefaultAsync<SupportAttachmentVM>(sql, new { TC = attachmentTC });
    }

    public async Task<List<SupportTicketVM>> GetTicketsAsync(string identityKey, bool isPrivileged, string? status = null, string? urgency = null, string? search = null, bool includeInternal = false)
    {
        try
        {
            await EnsureOpenAsync();
            const string sql = @"
                SELECT t.TC, t.TicketCode, t.Title, t.Description, t.RecordRef, t.Category, t.Urgency, t.Status,
                       t.PageUrl, t.PageName, t.BrowserInfo, t.AssignedTo, t.ResolutionNote,
                       t.ResolvedBy, t.ResolvedAt, t.ClosedAt, t.LastMessageAt, t.CompanyCode,
                       t.LUser, t.LDate, t.ModifyDate,
                       (
                           SELECT COUNT(1)
                           FROM dbo.Core_SupportMessage m WITH (NOLOCK)
                           LEFT JOIN dbo.Core_SupportTicketRead r WITH (NOLOCK)
                               ON r.TicketTC = t.TC AND r.LUser = @IdentityKey
                           WHERE m.TicketTC = t.TC
                             AND m.TC > ISNULL(r.LastReadMessageTC, 0)
                             AND m.LUser <> @IdentityKey
                             AND (@IncludeInternal = 1 OR m.IsInternalNote = 0)
                       ) AS UnreadCount,
                       (
                           SELECT COUNT(1)
                           FROM dbo.Core_SupportAttachment a WITH (NOLOCK)
                           LEFT JOIN dbo.Core_SupportMessage m2 WITH (NOLOCK) ON m2.TC = a.MessageTC
                           WHERE a.TicketTC = t.TC
                             AND (@IncludeInternal = 1 OR a.MessageTC IS NULL OR ISNULL(m2.IsInternalNote, 0) = 0)
                       ) AS AttachmentCount
                FROM dbo.Core_SupportTicket t WITH (NOLOCK)
                WHERE (@IsPriv = 1 OR t.LUser = @IdentityKey)
                  AND (@Status IS NULL OR @Status = '' OR t.Status = @Status)
                  AND (@Urgency IS NULL OR @Urgency = '' OR t.Urgency = @Urgency)
                  AND (
                        @Search IS NULL OR @Search = ''
                        OR t.TicketCode LIKE '%' + @Search + '%'
                        OR t.Title LIKE '%' + @Search + '%'
                        OR ISNULL(t.RecordRef, '') LIKE '%' + @Search + '%'
                        OR t.LUser LIKE '%' + @Search + '%'
                        OR ISNULL(t.PageName, '') LIKE '%' + @Search + '%'
                  )
                ORDER BY
                    CASE WHEN t.Status IN ('Open','In Progress','Waiting') THEN 0 ELSE 1 END,
                    CASE t.Urgency WHEN 'Urgent' THEN 0 WHEN 'Normal' THEN 1 ELSE 2 END,
                    t.LastMessageAt DESC";

            var tickets = (await _dbConnection.QueryAsync<SupportTicketVM>(sql, new
            {
                IdentityKey = identityKey.Trim(),
                IsPriv = isPrivileged ? 1 : 0,
                IncludeInternal = includeInternal ? 1 : 0,
                Status = string.IsNullOrWhiteSpace(status) ? null : status.Trim(),
                Urgency = string.IsNullOrWhiteSpace(urgency) ? null : urgency.Trim(),
                Search = string.IsNullOrWhiteSpace(search) ? null : search.Trim()
            })).ToList();

            // Attach AssignedDevelopers chips in one query
            if (tickets.Count > 0)
            {
                try
                {
                    var tcs = tickets.Select(t => t.TC).ToList();
                    const string assignSql = @"
                        SELECT td.TicketTC, d.TC, d.DevUsername, d.FullName, d.Email, d.IsLead, d.IsActive
                        FROM dbo.Core_SupportTicketDeveloper td WITH (NOLOCK)
                        INNER JOIN dbo.Core_SupportDeveloper d WITH (NOLOCK) ON d.TC = td.DeveloperTC
                        WHERE td.TicketTC IN @TCs
                        ORDER BY d.IsActive DESC, d.IsLead DESC, d.FullName ASC";
                    var rows = await _dbConnection.QueryAsync<dynamic>(assignSql, new { TCs = tcs });
                    var map = tickets.ToDictionary(t => t.TC);
                    foreach (var row in rows)
                    {
                        if (map.TryGetValue((decimal)row.TicketTC, out var ticket))
                        {
                            ticket.AssignedDevelopers.Add(new SupportDeveloperSummaryVM
                            {
                                TC = row.TC,
                                DevUsername = row.DevUsername,
                                FullName = row.FullName,
                                Email = row.Email,
                                IsLead = row.IsLead,
                                IsActive = row.IsActive
                            });
                        }
                    }

                    foreach (var ticket in tickets)
                    {
                        ticket.NeedsReassignment = ticket.Status is "Open" or "In Progress" or "Waiting"
                            && ticket.AssignedDevelopers.Count > 0
                            && !ticket.AssignedDevelopers.Any(d => d.IsActive);
                    }
                }
                catch (SqlException ex) when (ex.Number == 208) { }
            }

            return tickets;
        }
        catch (SqlException ex) when (ex.Number == 208)
        {
            return new List<SupportTicketVM>();
        }
    }

    public async Task<SupportTicketDetailVM?> GetTicketDetailAsync(decimal ticketTC, string identityKey, bool isPrivileged, bool includeInternal = false)
    {
        var ticket = await GetTicketAsync(ticketTC);
        if (ticket == null) return null;
        if (!isPrivileged && !string.Equals(ticket.LUser, identityKey, StringComparison.OrdinalIgnoreCase))
            return null;

        await EnsureOpenAsync();

        const string msgSql = @"
            SELECT TC, TicketTC, SenderRole, MessageText, IsInternalNote, LUser, LDate
            FROM dbo.Core_SupportMessage WITH (NOLOCK)
            WHERE TicketTC = @TicketTC
              AND (@IncludeInternal = 1 OR IsInternalNote = 0)
            ORDER BY TC ASC";

        var messages = (await _dbConnection.QueryAsync<SupportMessageVM>(msgSql, new
        {
            TicketTC = ticketTC,
            IncludeInternal = includeInternal ? 1 : 0
        })).ToList();

        const string attSql = @"
            SELECT a.TC, a.TicketTC, a.MessageTC, a.OriginalFileName, a.StoredFileName,
                   a.StoragePath, a.ContentType, a.FileSizeBytes, a.LUser, a.LDate,
                   ISNULL(m.IsInternalNote, 0) AS IsInternalNote
            FROM dbo.Core_SupportAttachment a WITH (NOLOCK)
            LEFT JOIN dbo.Core_SupportMessage m WITH (NOLOCK) ON m.TC = a.MessageTC
            WHERE a.TicketTC = @TicketTC
              AND (@IncludeInternal = 1 OR a.MessageTC IS NULL OR ISNULL(m.IsInternalNote, 0) = 0)
            ORDER BY a.TC ASC";

        var allAtts = (await _dbConnection.QueryAsync<SupportAttachmentVM>(attSql, new
        {
            TicketTC = ticketTC,
            IncludeInternal = includeInternal ? 1 : 0
        })).ToList();

        var msgMap = messages.ToDictionary(m => m.TC);
        var initialAtts = new List<SupportAttachmentVM>();
        foreach (var att in allAtts)
        {
            if (att.MessageTC.HasValue && msgMap.TryGetValue(att.MessageTC.Value, out var msg))
                msg.Attachments.Add(att);
            else if (!att.MessageTC.HasValue)
                initialAtts.Add(att);
        }

        if (!isPrivileged) ticket.ErrorLogJson = null;

        return new SupportTicketDetailVM
        {
            Ticket = ticket,
            Messages = messages,
            InitialAttachments = initialAtts
        };
    }

    public async Task<SupportMessageVM> AddMessageAsync(
        decimal ticketTC,
        string senderIdentityKey,
        string senderRole,
        string messageText,
        bool isInternalNote,
        string? ip)
    {
        await EnsureOpenAsync();

        const string insertSql = @"
            INSERT INTO dbo.Core_SupportMessage (TicketTC, SenderRole, MessageText, IsInternalNote, LUser, LDate, LIP)
            VALUES (@TicketTC, @SenderRole, @MessageText, @IsInternalNote, @LUser, GETDATE(), @LIP);
            SELECT CAST(SCOPE_IDENTITY() AS DECIMAL(18,0));";

        var msgTc = await _dbConnection.ExecuteScalarAsync<decimal>(insertSql, new
        {
            TicketTC = ticketTC,
            SenderRole = senderRole,
            MessageText = messageText.Trim(),
            IsInternalNote = isInternalNote,
            LUser = senderIdentityKey.Trim(),
            LIP = ip
        });

        // CRITICAL: Internal notes MUST NOT update LastMessageAt or ModifyDate
        if (!isInternalNote)
        {
            await _dbConnection.ExecuteAsync(
                "UPDATE dbo.Core_SupportTicket SET LastMessageAt = GETDATE(), ModifyDate = GETDATE() WHERE TC = @TicketTC",
                new { TicketTC = ticketTC });
        }

        return new SupportMessageVM
        {
            TC = msgTc,
            TicketTC = ticketTC,
            SenderRole = senderRole,
            MessageText = messageText.Trim(),
            IsInternalNote = isInternalNote,
            LUser = senderIdentityKey.Trim(),
            LDate = DateTime.Now
        };
    }

    public async Task<(bool Success, string ErrorMessage)> UpdateStatusAsync(
        decimal ticketTC,
        string newStatus,
        string actorIdentityKey,
        bool isPrivileged,
        string? resolutionNote,
        string? ip)
    {
        if (!AllowedStatuses.Contains(newStatus)) return (false, "Invalid status.");

        var ticket = await GetTicketAsync(ticketTC);
        if (ticket == null) return (false, "Ticket not found.");

        if (!isPrivileged)
        {
            if (!string.Equals(ticket.LUser, actorIdentityKey, StringComparison.OrdinalIgnoreCase))
                return (false, "Access denied.");
            if (newStatus != "Closed" && newStatus != "Open")
                return (false, "Users can only confirm resolved (Close) or Reopen a ticket.");
        }

        if (string.Equals(newStatus, "Resolved", StringComparison.OrdinalIgnoreCase))
        {
            if (string.IsNullOrWhiteSpace(resolutionNote))
                return (false, "A short resolution note (what was fixed and what the user should do) is required.");

            await _dbConnection.ExecuteAsync(@"
                UPDATE dbo.Core_SupportTicket
                SET Status = 'Resolved',
                    ResolutionNote = @ResolutionNote,
                    ResolvedBy = @Actor,
                    ResolvedAt = GETDATE(),
                    ClosedAt = NULL,
                    ModifyDate = GETDATE()
                WHERE TC = @TicketTC",
                new { TicketTC = ticketTC, ResolutionNote = resolutionNote.Trim(), Actor = actorIdentityKey.Trim() });

            await AddMessageAsync(ticketTC, actorIdentityKey, "System", $"Marked as Resolved: {resolutionNote.Trim()}", false, ip);
            return (true, string.Empty);
        }

        if (string.Equals(newStatus, "Open", StringComparison.OrdinalIgnoreCase))
        {
            // Reopen clears ResolvedAt & ResolvedBy so auto-close counts strictly from latest resolution
            await _dbConnection.ExecuteAsync(@"
                UPDATE dbo.Core_SupportTicket
                SET Status = 'Open',
                    ResolvedBy = NULL,
                    ResolvedAt = NULL,
                    ClosedAt = NULL,
                    ModifyDate = GETDATE()
                WHERE TC = @TicketTC",
                new { TicketTC = ticketTC });

            await AddMessageAsync(ticketTC, actorIdentityKey, "System", $"Ticket reopened by {actorIdentityKey}.", false, ip);
            return (true, string.Empty);
        }

        if (string.Equals(newStatus, "Closed", StringComparison.OrdinalIgnoreCase))
        {
            await _dbConnection.ExecuteAsync(@"
                UPDATE dbo.Core_SupportTicket
                SET Status = 'Closed',
                    ClosedAt = GETDATE(),
                    ModifyDate = GETDATE()
                WHERE TC = @TicketTC",
                new { TicketTC = ticketTC });

            await AddMessageAsync(ticketTC, actorIdentityKey, "System", $"Ticket closed by {actorIdentityKey}.", false, ip);
            return (true, string.Empty);
        }

        await _dbConnection.ExecuteAsync(
            "UPDATE dbo.Core_SupportTicket SET Status = @Status, ModifyDate = GETDATE() WHERE TC = @TicketTC",
            new { TicketTC = ticketTC, Status = newStatus });
        await AddMessageAsync(ticketTC, actorIdentityKey, "System", $"Status changed to {newStatus} by {actorIdentityKey}.", false, ip);
        return (true, string.Empty);
    }

    public async Task MarkTicketReadAsync(decimal ticketTC, string identityKey)
    {
        if (string.IsNullOrWhiteSpace(identityKey)) return;
        await EnsureOpenAsync();

        const string sql = @"
            DECLARE @MaxMsgTC NUMERIC(18,0) = ISNULL((
                SELECT MAX(TC) FROM dbo.Core_SupportMessage WITH (NOLOCK) WHERE TicketTC = @TicketTC
            ), 0);

            IF EXISTS (SELECT 1 FROM dbo.Core_SupportTicketRead WHERE TicketTC = @TicketTC AND LUser = @LUser)
                UPDATE dbo.Core_SupportTicketRead
                SET LastReadMessageTC = CASE WHEN @MaxMsgTC > LastReadMessageTC THEN @MaxMsgTC ELSE LastReadMessageTC END,
                    ModifyDate = GETDATE()
                WHERE TicketTC = @TicketTC AND LUser = @LUser;
            ELSE
                INSERT INTO dbo.Core_SupportTicketRead (TicketTC, LUser, LastReadMessageTC, ModifyDate)
                VALUES (@TicketTC, @LUser, @MaxMsgTC, GETDATE());";

        await _dbConnection.ExecuteAsync(sql, new { TicketTC = ticketTC, LUser = identityKey.Trim() });
    }

    public async Task<int> GetTotalUnreadCountAsync(string identityKey, bool isPrivileged, bool includeInternal = false)
    {
        if (string.IsNullOrWhiteSpace(identityKey)) return 0;
        try
        {
            await EnsureOpenAsync();
            const string sql = @"
                SELECT COUNT(1)
                FROM dbo.Core_SupportMessage m WITH (NOLOCK)
                INNER JOIN dbo.Core_SupportTicket t WITH (NOLOCK) ON t.TC = m.TicketTC
                LEFT JOIN dbo.Core_SupportTicketRead r WITH (NOLOCK)
                    ON r.TicketTC = t.TC AND r.LUser = @IdentityKey
                WHERE (@IsPriv = 1 OR t.LUser = @IdentityKey)
                  AND m.LUser <> @IdentityKey
                  AND m.TC > ISNULL(r.LastReadMessageTC, 0)
                  AND (@IncludeInternal = 1 OR m.IsInternalNote = 0)";

            return await _dbConnection.ExecuteScalarAsync<int>(sql, new
            {
                IdentityKey = identityKey.Trim(),
                IsPriv = isPrivileged ? 1 : 0,
                IncludeInternal = includeInternal ? 1 : 0
            });
        }
        catch (SqlException ex) when (ex.Number == 208)
        {
            return 0;
        }
    }

    public async Task<SupportMonthlySummaryVM> GetMonthlySummaryAsync(int year, int month)
    {
        await EnsureOpenAsync();
        var start = new DateTime(year, month, 1);
        var end = start.AddMonths(1);
        var summary = new SupportMonthlySummaryVM { Year = year, Month = month };

        const string countsSql = @"
            SELECT COUNT(1) AS TotalTickets,
                   SUM(CASE WHEN Status IN ('Open','In Progress','Waiting') THEN 1 ELSE 0 END) AS OpenCount,
                   SUM(CASE WHEN Status = 'Resolved' THEN 1 ELSE 0 END) AS ResolvedCount,
                   SUM(CASE WHEN Status = 'Closed' THEN 1 ELSE 0 END) AS ClosedCount,
                   SUM(CASE WHEN Urgency = 'Urgent' THEN 1 ELSE 0 END) AS UrgentCount
            FROM dbo.Core_SupportTicket WITH (NOLOCK)
            WHERE LDate >= @Start AND LDate < @End";

        var totals = await _dbConnection.QueryFirstOrDefaultAsync<dynamic>(countsSql, new { Start = start, End = end });
        if (totals != null)
        {
            summary.TotalTickets = (int)(totals.TotalTickets ?? 0);
            summary.OpenCount = (int)(totals.OpenCount ?? 0);
            summary.ResolvedCount = (int)(totals.ResolvedCount ?? 0);
            summary.ClosedCount = (int)(totals.ClosedCount ?? 0);
            summary.UrgentCount = (int)(totals.UrgentCount ?? 0);
        }

        summary.ByPage = (await _dbConnection.QueryAsync<SupportSummaryRowVM>(@"
            SELECT TOP 15 ISNULL(NULLIF(LTRIM(RTRIM(PageName)), ''), 'Unknown') AS Label, COUNT(1) AS Count
            FROM dbo.Core_SupportTicket WITH (NOLOCK) WHERE LDate >= @Start AND LDate < @End
            GROUP BY ISNULL(NULLIF(LTRIM(RTRIM(PageName)), ''), 'Unknown') ORDER BY COUNT(1) DESC",
            new { Start = start, End = end })).ToList();

        summary.ByCategory = (await _dbConnection.QueryAsync<SupportSummaryRowVM>(@"
            SELECT ISNULL(NULLIF(LTRIM(RTRIM(Category)), ''), 'Other') AS Label, COUNT(1) AS Count
            FROM dbo.Core_SupportTicket WITH (NOLOCK) WHERE LDate >= @Start AND LDate < @End
            GROUP BY ISNULL(NULLIF(LTRIM(RTRIM(Category)), ''), 'Other') ORDER BY COUNT(1) DESC",
            new { Start = start, End = end })).ToList();

        summary.ByUrgency = (await _dbConnection.QueryAsync<SupportSummaryRowVM>(@"
            SELECT CASE Urgency WHEN 'Urgent' THEN 'I can''t work' WHEN 'Low' THEN 'Small issue' ELSE 'I can work around it' END AS Label,
                   COUNT(1) AS Count
            FROM dbo.Core_SupportTicket WITH (NOLOCK) WHERE LDate >= @Start AND LDate < @End
            GROUP BY Urgency ORDER BY COUNT(1) DESC",
            new { Start = start, End = end })).ToList();

        summary.ByStatus = (await _dbConnection.QueryAsync<SupportSummaryRowVM>(@"
            SELECT Status AS Label, COUNT(1) AS Count
            FROM dbo.Core_SupportTicket WITH (NOLOCK) WHERE LDate >= @Start AND LDate < @End
            GROUP BY Status ORDER BY COUNT(1) DESC",
            new { Start = start, End = end })).ToList();

        return summary;
    }

    public async Task<List<SupportTicketVM>> GetUnansweredUrgentTicketsAsync(int reminderMinutes)
    {
        try
        {
            await EnsureOpenAsync();
            const string sql = @"
                SELECT t.TC, t.TicketCode, t.Title, t.Urgency, t.Status, t.LUser, t.LDate, t.PageName, t.RecordRef
                FROM dbo.Core_SupportTicket t WITH (NOLOCK)
                WHERE t.Status = 'Open'
                  AND t.Urgency = 'Urgent'
                  AND DATEDIFF(MINUTE, t.LDate, GETDATE()) >= @Minutes
                  AND NOT EXISTS (
                      SELECT 1 FROM dbo.Core_SupportMessage m WITH (NOLOCK)
                      WHERE m.TicketTC = t.TC AND m.SenderRole = 'Developer' AND m.IsInternalNote = 0
                  )";
            return (await _dbConnection.QueryAsync<SupportTicketVM>(sql, new { Minutes = Math.Max(10, reminderMinutes) })).ToList();
        }
        catch (SqlException ex) when (ex.Number == 208) { return new List<SupportTicketVM>(); }
    }

    public async Task<List<SupportTicketVM>> AutoCloseStaleResolvedTicketsAsync(int autoCloseDays)
    {
        try
        {
            await EnsureOpenAsync();
            var days = Math.Max(1, autoCloseDays);
            const string findSql = @"
                SELECT TC, TicketCode, Title, LUser, ResolvedAt
                FROM dbo.Core_SupportTicket WITH (NOLOCK)
                WHERE Status = 'Resolved'
                  AND ResolvedAt IS NOT NULL
                  AND DATEDIFF(DAY, ResolvedAt, GETDATE()) >= @Days";

            var stale = (await _dbConnection.QueryAsync<SupportTicketVM>(findSql, new { Days = days })).ToList();
            foreach (var ticket in stale)
            {
                await _dbConnection.ExecuteAsync(@"
                    UPDATE dbo.Core_SupportTicket
                    SET Status = 'Closed', ClosedAt = GETDATE(), ModifyDate = GETDATE()
                    WHERE TC = @TC AND Status = 'Resolved'", new { ticket.TC });
                await AddMessageAsync(ticket.TC, "System", "System",
                    $"Ticket automatically closed after {days} days with no response since resolution.", false, null);
            }
            return stale;
        }
        catch (SqlException ex) when (ex.Number == 208) { return new List<SupportTicketVM>(); }
    }

    private static string NormalizeUrgency(string? urgency)
    {
        if (string.Equals(urgency, "Urgent", StringComparison.OrdinalIgnoreCase)) return "Urgent";
        if (string.Equals(urgency, "Low", StringComparison.OrdinalIgnoreCase)) return "Low";
        return "Normal";
    }

    private static string SanitizeErrorLogJson(string? json)
    {
        if (string.IsNullOrWhiteSpace(json)) return string.Empty;
        var clean = json.Trim();
        if (clean.Length > 8000) clean = clean.Substring(0, 8000);
        return Regex.Replace(clean, @"(?i)(token|access_token|password|pwd|secret|apikey|api_key|sig)=([^&""'\s]+)", "$1=[REDACTED]");
    }
}
