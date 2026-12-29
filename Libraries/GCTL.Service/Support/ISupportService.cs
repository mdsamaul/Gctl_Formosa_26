using System;
using System.Collections.Generic;
using System.Threading.Tasks;
using GCTL.Core.ViewModels.Support;

namespace GCTL.Service.Support;

public interface ISupportService
{
    Task<SupportSettingsVM> GetSettingsAsync();
    Task<bool> SaveSettingsAsync(SupportSettingsVM settings, string username, string? ip);

    // Strictly checks ERP Admin status from Core_UserInfo (NOT by matching developer usernames!)
    Task<bool> IsErpAdminAsync(string username);
    Task<List<string>> GetErpAdminUsernamesAsync();
    Task<string?> GetUserEmailAsync(string username);

    // Standalone Support Developer table (soft-deactivate only, never delete)
    Task<List<SupportDeveloperVM>> GetDevelopersAsync(bool activeOnly = false);
    Task<SupportDeveloperVM?> GetDeveloperByTCAsync(decimal developerTC);
    Task<bool> ValidateDeveloperStampAsync(decimal developerTC, Guid securityStamp);
    Task<SupportDevAuthResult> AuthenticateDeveloperAsync(string devUsername, string password);
    Task<(bool Success, string Message, SupportDeveloperVM? Developer)> SaveDeveloperAsync(SaveSupportDeveloperRequest request, string actorUsername, string? ip);
    Task<(bool Success, string Message, List<SupportTicketVM> AffectedTickets)> SetDeveloperActiveAsync(decimal developerTC, bool isActive, string actorUsername, string? ip);
    Task<(bool Success, string Message)> ResetDeveloperPasswordAsync(decimal developerTC, string newPassword, string actorUsername, string? ip);

    // Multi-developer ticket assignments & email routing
    Task<bool> SetTicketDevelopersAsync(decimal ticketTC, List<decimal> developerTCs, string actorUsername);
    Task<bool> ClaimTicketAsync(decimal ticketTC, decimal developerTC, string actorUsername);
    Task<List<SupportDeveloperSummaryVM>> GetTicketDevelopersAsync(decimal ticketTC);
    Task<SupportEmailRouting> GetNewTicketEmailRoutingAsync();
    Task<SupportEmailRouting> GetEscalationEmailRoutingAsync(decimal ticketTC);
    Task<List<string>> GetLeadDeveloperEmailsAsync();

    // Tickets, messages, attachments
    Task<SupportTicketCreateResult> CreateTicketAsync(SupportTicketCreateRequest request);
    Task SaveAttachmentsAsync(List<SupportAttachmentVM> attachments);
    Task<SupportTicketVM?> GetTicketAsync(decimal ticketTC);
    Task<SupportTicketDetailVM?> GetTicketDetailAsync(decimal ticketTC, string identityKey, bool isPrivileged, bool includeInternal = false);
    Task<List<SupportTicketVM>> GetTicketsAsync(string identityKey, bool isPrivileged, string? status = null, string? urgency = null, string? search = null, bool includeInternal = false);
    Task<SupportAttachmentVM?> GetAttachmentAsync(decimal attachmentTC);

    Task<SupportMessageVM> AddMessageAsync(
        decimal ticketTC,
        string senderIdentityKey,
        string senderRole,
        string messageText,
        bool isInternalNote,
        string? ip);

    Task<(bool Success, string ErrorMessage)> UpdateStatusAsync(
        decimal ticketTC,
        string newStatus,
        string actorIdentityKey,
        bool isPrivileged,
        string? resolutionNote,
        string? ip);

    Task MarkTicketReadAsync(decimal ticketTC, string identityKey);
    Task<int> GetTotalUnreadCountAsync(string identityKey, bool isPrivileged, bool includeInternal = false);

    Task<SupportMonthlySummaryVM> GetMonthlySummaryAsync(int year, int month);
    Task<List<SupportTicketVM>> GetUnansweredUrgentTicketsAsync(int reminderMinutes);
    Task<List<SupportTicketVM>> AutoCloseStaleResolvedTicketsAsync(int autoCloseDays);
}
