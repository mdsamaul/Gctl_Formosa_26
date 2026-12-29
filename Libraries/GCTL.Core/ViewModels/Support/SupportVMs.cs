using System;
using System.Collections.Generic;

namespace GCTL.Core.ViewModels.Support;

public class SupportTicketCreateRequest
{
    public Guid? ClientRequestId { get; set; }
    public string Title { get; set; } = string.Empty;
    public string Description { get; set; } = string.Empty;
    public string? RecordRef { get; set; }
    public string Category { get; set; } = "Bug";          // Bug | Enhancement | Data Fix | Question
    public string Urgency { get; set; } = "Normal";        // Low | Normal | Urgent
    public string? PageUrl { get; set; }
    public string? PageName { get; set; }
    public string? BrowserInfo { get; set; }
    public string? ErrorLogJson { get; set; }
    public string? CompanyCode { get; set; }
    public string LUser { get; set; } = string.Empty;
    public string? LIP { get; set; }
    public string? LMAC { get; set; }
}

public class SupportTicketVM
{
    public decimal TC { get; set; }
    public string TicketCode { get; set; } = string.Empty;
    public string Title { get; set; } = string.Empty;
    public string Description { get; set; } = string.Empty;
    public string? RecordRef { get; set; }
    public string Category { get; set; } = "Bug";
    public string Urgency { get; set; } = "Normal";
    public string UrgencyLabel => Urgency switch
    {
        "Urgent" => "I can't work",
        "Low" => "Small issue",
        _ => "I can work around it"
    };
    public string Status { get; set; } = "Open";
    public string? PageUrl { get; set; }
    public string? PageName { get; set; }
    public string? BrowserInfo { get; set; }
    public string? ErrorLogJson { get; set; }
    public string? AssignedTo { get; set; }
    public string? ResolutionNote { get; set; }
    public string? ResolvedBy { get; set; }
    public DateTime? ResolvedAt { get; set; }
    public DateTime? ClosedAt { get; set; }
    public DateTime LastMessageAt { get; set; }
    public string? CompanyCode { get; set; }
    public string LUser { get; set; } = string.Empty;
    public DateTime LDate { get; set; }
    public DateTime? ModifyDate { get; set; }
    public int UnreadCount { get; set; }
    public int AttachmentCount { get; set; }
    public bool NeedsReassignment { get; set; }
    public List<SupportDeveloperSummaryVM> AssignedDevelopers { get; set; } = new();
}

public class SupportDeveloperSummaryVM
{
    public decimal TC { get; set; }
    public string DevUsername { get; set; } = string.Empty;
    public string FullName { get; set; } = string.Empty;
    public string Email { get; set; } = string.Empty;
    public bool IsLead { get; set; }
    public bool IsActive { get; set; }
}

public class SupportDeveloperVM
{
    public decimal TC { get; set; }
    public string DevUsername { get; set; } = string.Empty;
    public string FullName { get; set; } = string.Empty;
    public string Email { get; set; } = string.Empty;
    public Guid SecurityStamp { get; set; }
    public int FailedLoginCount { get; set; }
    public DateTime? LockoutUntil { get; set; }
    public bool IsLead { get; set; }
    public bool IsActive { get; set; } = true;
    public bool ReceiveEmail { get; set; } = true;
    public DateTime? LastLoginAt { get; set; }
    public string? LUser { get; set; }
    public DateTime LDate { get; set; }
    public DateTime? ModifyDate { get; set; }
}

public class SaveSupportDeveloperRequest
{
    public decimal? TC { get; set; }
    public string DevUsername { get; set; } = string.Empty;
    public string FullName { get; set; } = string.Empty;
    public string Email { get; set; } = string.Empty;
    public string? Password { get; set; }
    public bool IsLead { get; set; }
    public bool IsActive { get; set; } = true;
    public bool ReceiveEmail { get; set; } = true;
}

public class ResetDeveloperPasswordRequest
{
    public decimal DeveloperTC { get; set; }
    public string NewPassword { get; set; } = string.Empty;
}

public class SupportDevAuthResult
{
    public bool Success { get; set; }
    public string ErrorMessage { get; set; } = string.Empty;
    public SupportDeveloperVM? Developer { get; set; }
}

public class SupportTicketAssignDevsRequest
{
    public decimal TicketTC { get; set; }
    public List<decimal> DeveloperTCs { get; set; } = new();
}

public class SupportEmailRouting
{
    public List<string> To { get; set; } = new();
    public List<string> Cc { get; set; } = new();
    public string Mode { get; set; } = "GroupCC"; // GroupCC | Individual
}

public class SupportMessageVM
{
    public decimal TC { get; set; }
    public decimal TicketTC { get; set; }
    public string SenderRole { get; set; } = "User";       // User | Developer | System
    public string MessageText { get; set; } = string.Empty;
    public bool IsInternalNote { get; set; }
    public string LUser { get; set; } = string.Empty;
    public DateTime LDate { get; set; }
    public List<SupportAttachmentVM> Attachments { get; set; } = new();
}

public class SupportAttachmentVM
{
    public decimal TC { get; set; }
    public decimal TicketTC { get; set; }
    public decimal? MessageTC { get; set; }
    public string OriginalFileName { get; set; } = string.Empty;
    public string StoredFileName { get; set; } = string.Empty;
    public string StoragePath { get; set; } = string.Empty;
    public string? ContentType { get; set; }
    public long FileSizeBytes { get; set; }
    public string LUser { get; set; } = string.Empty;
    public DateTime LDate { get; set; }
    public bool IsInternalNote { get; set; }
}

public class SupportTicketDetailVM
{
    public SupportTicketVM Ticket { get; set; } = new();
    public List<SupportMessageVM> Messages { get; set; } = new();
    public List<SupportAttachmentVM> InitialAttachments { get; set; } = new();
}

public class SupportSettingsVM
{
    public decimal TC { get; set; } = 1;
    public string DeveloperEmails { get; set; } = string.Empty;
    public string DeveloperUsernames { get; set; } = "admin";
    public int MaxFileSizeMb { get; set; } = 10;
    public int MaxEmailTotalMb { get; set; } = 15;
    public string AllowedExtensions { get; set; } = ".png,.jpg,.jpeg,.webp,.pdf,.xlsx,.xls,.docx,.doc,.txt";
    public bool AutoEmailOnReply { get; set; }
    public bool EmailUserOnResolve { get; set; } = true;
    public int UrgentReminderMinutes { get; set; } = 60;
    public int AutoCloseDays { get; set; } = 7;
    public string EmailSendMode { get; set; } = "GroupCC"; // GroupCC | Individual
    public string? LUser { get; set; }
    public DateTime? ModifyDate { get; set; }
}

public class SupportMonthlySummaryVM
{
    public int Year { get; set; }
    public int Month { get; set; }
    public int TotalTickets { get; set; }
    public int OpenCount { get; set; }
    public int ResolvedCount { get; set; }
    public int ClosedCount { get; set; }
    public int UrgentCount { get; set; }
    public List<SupportSummaryRowVM> ByPage { get; set; } = new();
    public List<SupportSummaryRowVM> ByCategory { get; set; } = new();
    public List<SupportSummaryRowVM> ByUrgency { get; set; } = new();
    public List<SupportSummaryRowVM> ByStatus { get; set; } = new();
}

public class SupportSummaryRowVM
{
    public string Label { get; set; } = string.Empty;
    public int Count { get; set; }
}

public class SupportStatusUpdateRequest
{
    public decimal TicketTC { get; set; }
    public string Status { get; set; } = string.Empty;
    public string? ResolutionNote { get; set; }
}

public class SupportAssignRequest
{
    public decimal TicketTC { get; set; }
    public string? AssignedTo { get; set; }
}

public class SupportTicketCreateResult
{
    public bool Success { get; set; }
    public bool WasDuplicate { get; set; }
    public string Message { get; set; } = string.Empty;
    public SupportTicketVM? Ticket { get; set; }
    public List<SupportAttachmentVM> Attachments { get; set; } = new();
}

public class SupportSendMessageRequest
{
    public decimal TicketTC { get; set; }
    public string MessageText { get; set; } = string.Empty;
    public bool IsInternalNote { get; set; }
}
