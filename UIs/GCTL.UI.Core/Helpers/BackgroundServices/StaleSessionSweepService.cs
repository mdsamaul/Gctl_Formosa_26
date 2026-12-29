using GCTL.Data.Context;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Caching.Memory;
using Microsoft.Extensions.Configuration;

namespace GCTL.UI.Core.Helpers.BackgroundServices
{
    public class StaleSessionSweepService : BackgroundService
    {
        private readonly IServiceScopeFactory _scopeFactory;
        private readonly IMemoryCache _cache;
        private readonly int _timeoutMinutes;
        private readonly TimeSpan _sessionTimeout;

        public StaleSessionSweepService(IServiceScopeFactory scopeFactory, IMemoryCache cache, IConfiguration configuration)
        {
            _scopeFactory = scopeFactory;
            _cache = cache;
            _timeoutMinutes = configuration.GetValue<int>("SessionSettings:IdleTimeoutMinutes", 20);
            _sessionTimeout = TimeSpan.FromMinutes(_timeoutMinutes);
        }

        protected override async Task ExecuteAsync(CancellationToken stoppingToken)
        {
            using var timer = new PeriodicTimer(TimeSpan.FromMinutes(2));
            while (await timer.WaitForNextTickAsync(stoppingToken))
            {
                try
                {
                    using var scope = _scopeFactory.CreateScope();
                    var dbContext = scope.ServiceProvider.GetRequiredService<GctlHrmContext>();

                    var cutoff = DateTime.Now - _sessionTimeout;
                    var openLogs = await dbContext.CoreUserLogs
                        .AsNoTracking()
                        .Where(l => l.LogoutDate == null && l.SessionId != null && l.SessionId != "")
                        .Select(l => new { l.UlogId, l.SessionId, l.LoginDate })
                        .ToListAsync(stoppingToken);

                    var expiredUncachedIds = new List<int>();

                    foreach (var log in openLogs)
                    {
                        var cacheKey = $"UserSession_LastActivity_{log.SessionId}";
                        if (_cache.TryGetValue(cacheKey, out DateTime lastActivity))
                        {
                            if (lastActivity < cutoff)
                            {
                                await dbContext.CoreUserLogs
                                    .Where(l => l.UlogId == log.UlogId && l.LogoutDate == null)
                                    .ExecuteUpdateAsync(s => s.SetProperty(l => l.LogoutDate, lastActivity), stoppingToken);
                                _cache.Remove(cacheKey);
                            }
                        }
                        else if (log.LoginDate.HasValue && log.LoginDate.Value < cutoff)
                        {
                            expiredUncachedIds.Add(log.UlogId);
                        }
                    }

                    if (expiredUncachedIds.Count > 0)
                    {
                        await dbContext.CoreUserLogs
                            .Where(l => expiredUncachedIds.Contains(l.UlogId) && l.LogoutDate == null && l.LoginDate.HasValue)
                            .ExecuteUpdateAsync(s => s.SetProperty(l => l.LogoutDate, l => l.LoginDate!.Value.AddMinutes(_timeoutMinutes)), stoppingToken);
                    }
                }
                catch
                {
                    // Best-effort background service; avoid unhandled background crash
                }
            }
        }
    }
}
