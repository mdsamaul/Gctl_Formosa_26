using System;
using System.Collections.Generic;
using System.Linq;
using System.Net;
using System.Threading;
using System.Threading.Tasks;
using GCTL.Core.ViewModels.Notifications;
using GCTL.Service.EmailService;
using GCTL.Service.Notifications;
using GCTL.Service.Support;
using GCTL.UI.Core.Hubs;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;

namespace GCTL.UI.Core.Services;

public class SupportFollowUpWorker : BackgroundService
{
    private readonly IServiceScopeFactory _scopeFactory;
    private readonly ILogger<SupportFollowUpWorker> _logger;

    public SupportFollowUpWorker(IServiceScopeFactory scopeFactory, ILogger<SupportFollowUpWorker> logger)
    {
        _scopeFactory = scopeFactory;
        _logger = logger;
    }

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        await Task.Delay(TimeSpan.FromMinutes(1), stoppingToken);

        while (!stoppingToken.IsCancellationRequested)
        {
            try
            {
                using var scope = _scopeFactory.CreateScope();
                var supportService = scope.ServiceProvider.GetRequiredService<ISupportService>();
                var notifService = scope.ServiceProvider.GetRequiredService<INotificationService>();
                // PAUSED FOR NOW: emailService only needed for urgent ticket escalation below
                // var emailService = scope.ServiceProvider.GetRequiredService<IEmailService>();
                var notifHub = scope.ServiceProvider.GetRequiredService<IHubContext<NotificationHub>>();
                var supportHub = scope.ServiceProvider.GetRequiredService<IHubContext<SupportChatHub>>();

                var settings = await supportService.GetSettingsAsync();

                // 1) PAUSED FOR NOW: Urgent unanswered tickets -> alert ERP Admins (in-app) + Lead & active developers (email + live hub)
                /*
                var urgentList = await supportService.GetUnansweredUrgentTicketsAsync(settings.UrgentReminderMinutes);
                if (urgentList.Count > 0)
                {
                    var adminUsers = await supportService.GetErpAdminUsernamesAsync();
                    var leadEmails = await supportService.GetLeadDeveloperEmailsAsync();

                    foreach (var ticket in urgentList)
                    {
                        var notifRes = await notifService.SendAsync(new SendNotificationRequest
                        {
                            UniqueKey = $"SUP-URGENT-REMIND-{ticket.TicketCode}",
                            Title = $"Urgent Ticket Needs Reply: {ticket.TicketCode}",
                            Message = $"{ticket.LUser} reported \"{ticket.Title}\" (I can't work) with no developer reply yet.",
                            NotificationType = "Warning",
                            LinkUrl = $"/Support/Index?ticketTC={ticket.TC:0}",
                            TargetType = "User",
                            TargetUsers = adminUsers,
                            CreatedBy = "SupportBot"
                        });

                        if (notifRes.Success && !notifRes.WasDuplicate && notifRes.Payload != null)
                        {
                            foreach (var recipient in notifRes.Recipients)
                            {
                                await notifHub.Clients
                                    .Group(NotificationHub.UserGroup(recipient))
                                    .SendAsync("ReceiveNotification", notifRes.Payload, stoppingToken);
                            }

                            // Also notify Lead & active developers by email & live SupportChatHub
                            var escalation = await supportService.GetEscalationEmailRoutingAsync(ticket.TC);
                            var subject = $"[URGENT REMINDER] {ticket.TicketCode} - {ticket.Title}";
                            var body = $"<h3>Unanswered Urgent Support Ticket</h3>" +
                                       $"<p><strong>Ticket:</strong> {WebUtility.HtmlEncode(ticket.TicketCode)}<br/>" +
                                       $"<strong>Title:</strong> {WebUtility.HtmlEncode(ticket.Title)}<br/>" +
                                       $"<strong>Reported By:</strong> {WebUtility.HtmlEncode(ticket.LUser)}</p>" +
                                       $"<p>No developer has replied within {settings.UrgentReminderMinutes} minutes. Please claim or respond.</p>";

                            if (escalation.Mode == "Individual")
                            {
                                foreach (var addr in escalation.To.Concat(escalation.Cc).Distinct(StringComparer.OrdinalIgnoreCase))
                                    await emailService.SendEmailWithAttachmentsAsync(new[] { addr }, subject, body);
                            }
                            else if (escalation.To.Count > 0 || leadEmails.Count > 0)
                            {
                                var toList = leadEmails.Count > 0 ? leadEmails : escalation.To;
                                var ccList = escalation.To.Concat(escalation.Cc).Where(e => !toList.Contains(e, StringComparer.OrdinalIgnoreCase)).ToList();
                                await emailService.SendEmailWithAttachmentsAsync(toList, subject, body, null, ccList);
                            }

                            await supportHub.Clients.Group(SupportChatHub.DevsGroup)
                                .SendAsync("SupportUrgentReminder", new { ticketTC = ticket.TC, ticketCode = ticket.TicketCode, title = ticket.Title }, stoppingToken);
                        }
                    }
                }
                */

                // 2) Auto-close resolved tickets idle for AutoCloseDays (counted strictly from latest ResolvedAt)
                var closed = await supportService.AutoCloseStaleResolvedTicketsAsync(settings.AutoCloseDays);
                foreach (var ticket in closed)
                {
                    await supportHub.Clients
                        .Group(SupportChatHub.TicketPublicGroup(ticket.TC))
                        .SendAsync("SupportStatusChanged", new { ticketTC = ticket.TC, status = "Closed" }, stoppingToken);

                    if (!ticket.LUser.StartsWith("dev:", StringComparison.OrdinalIgnoreCase))
                    {
                        var notifRes = await notifService.SendAsync(new SendNotificationRequest
                        {
                            UniqueKey = $"SUP-AUTOCLOSE-{ticket.TicketCode}-{ticket.ResolvedAt:yyyyMMddHHmm}",
                            Title = $"Ticket Auto-Closed: {ticket.TicketCode}",
                            Message = $"\"{ticket.Title}\" was closed automatically after {settings.AutoCloseDays} days with no response.",
                            NotificationType = "Info",
                            LinkUrl = $"/Support/Index?ticketTC={ticket.TC:0}",
                            TargetType = "User",
                            TargetUsers = new List<string> { ticket.LUser },
                            CreatedBy = "SupportBot"
                        });

                        if (notifRes.Success && !notifRes.WasDuplicate && notifRes.Payload != null)
                        {
                            await notifHub.Clients
                                .Group(NotificationHub.UserGroup(ticket.LUser))
                                .SendAsync("ReceiveNotification", notifRes.Payload, stoppingToken);
                        }
                    }
                }
            }
            catch (Exception ex) when (!stoppingToken.IsCancellationRequested)
            {
                _logger.LogWarning(ex, "SupportFollowUpWorker cycle failed.");
            }

            await Task.Delay(TimeSpan.FromMinutes(15), stoppingToken);
        }
    }
}
