using GCTL.Service.Support;
using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Authentication.Cookies;
using Microsoft.AspNetCore.DataProtection;
using Microsoft.Extensions.Caching.Memory;
using Microsoft.Extensions.FileProviders;
using Serilog;

namespace GCTL.UI.Core.Extensions
{
    public static class ProgramSetupExtensions
    {
        public static WebApplicationBuilder AddAppLogging(this WebApplicationBuilder builder)
        {
            Log.Logger = new LoggerConfiguration()
                .ReadFrom.Configuration(builder.Configuration)
                .Enrich.FromLogContext()
                .WriteTo.Console()
                .CreateLogger();

            builder.Host.UseSerilog();
            return builder;
        }

        public static IServiceCollection AddAppDataProtection(this IServiceCollection services, IWebHostEnvironment environment)
        {
            var keysFolder = new DirectoryInfo(Path.Combine(environment.ContentRootPath, "App_Data", "Keys"));
            if (!keysFolder.Exists)
                keysFolder.Create();

            services.AddDataProtection()
                .PersistKeysToFileSystem(keysFolder)
                .SetApplicationName("GCTL.UI.Core");

            return services;
        }

        public static IServiceCollection AddAppCachingAndSession(this IServiceCollection services)
        {
            services.AddMemoryCache(options =>
            {
                options.CompactionPercentage = 0.25;
                options.ExpirationScanFrequency = TimeSpan.FromMinutes(2);
            });
            services.AddDistributedMemoryCache();
            services.AddSession(options =>
            {
                options.IdleTimeout = TimeSpan.FromMinutes(30);
                options.Cookie.Name = ".GCTL.Formosa.Session";
                options.Cookie.Path = "/";
                options.Cookie.HttpOnly = true;
                options.Cookie.IsEssential = true;
                options.Cookie.SameSite = SameSiteMode.Lax;
                options.Cookie.SecurePolicy = CookieSecurePolicy.SameAsRequest;
            });

            return services;
        }

        public static IServiceCollection AddAppCookieAuthentication(this IServiceCollection services)
        {
            services.AddAuthentication(CookieAuthenticationDefaults.AuthenticationScheme)
                .AddCookie(options =>
                {
                    options.LoginPath = "/Account/Login";
                    options.LogoutPath = "/Account/Logout";
                    options.AccessDeniedPath = "/Account/AccessDenied";
                    options.Cookie.Name = ".GCTL.Formosa.Auth";
                    options.Cookie.Path = "/";
                    options.ExpireTimeSpan = TimeSpan.FromHours(8);
                    options.SlidingExpiration = true;
                    options.Cookie.HttpOnly = true;
                    options.Cookie.IsEssential = true;
                    options.Cookie.SameSite = SameSiteMode.Lax;
                    options.Cookie.SecurePolicy = CookieSecurePolicy.SameAsRequest;
                    options.Events = new CookieAuthenticationEvents
                    {
                        OnValidatePrincipal = async context =>
                        {
                            var expiresUtc = context.Properties.ExpiresUtc;
                            if (expiresUtc.HasValue && expiresUtc.Value < DateTimeOffset.UtcNow)
                            {
                                context.RejectPrincipal();
                                await context.HttpContext.SignOutAsync(CookieAuthenticationDefaults.AuthenticationScheme);
                                return;
                            }

                            var cache = context.HttpContext.RequestServices.GetService<IMemoryCache>();
                            var username = context.Principal?.Identity?.Name;
                            if (cache != null && !string.IsNullOrEmpty(username) &&
                                cache.TryGetValue($"User_ReauthRequired_{username.Trim().ToLowerInvariant()}", out DateTime reauthAtUtc))
                            {
                                var issuedUtc = context.Properties.IssuedUtc;
                                if (!issuedUtc.HasValue || issuedUtc.Value.UtcDateTime < reauthAtUtc)
                                {
                                    context.RejectPrincipal();
                                    await context.HttpContext.SignOutAsync(CookieAuthenticationDefaults.AuthenticationScheme);
                                    return;
                                }
                            }

                            var sessionId = context.Principal?.FindFirst("SessionId")?.Value;
                            if (!string.IsNullOrEmpty(sessionId))
                            {
                                if (cache != null && cache.TryGetValue($"Session_Terminated_{sessionId}", out _))
                                {
                                    context.RejectPrincipal();
                                    await context.HttpContext.SignOutAsync(CookieAuthenticationDefaults.AuthenticationScheme);
                                    return;
                                }

                                cache?.Set($"UserSession_LastActivity_{sessionId}", DateTime.Now, TimeSpan.FromHours(1));
                            }
                        }
                    };
                })
.AddCookie("SupportDevCookie", options =>
{
    options.Cookie.Name = ".GCTL.SupportDev.Auth";
    options.Cookie.HttpOnly = true;
    options.Cookie.SameSite = SameSiteMode.Lax;
    options.Cookie.SecurePolicy = CookieSecurePolicy.SameAsRequest;
    options.LoginPath = "/Support/DevLogin";
    options.ExpireTimeSpan = TimeSpan.FromHours(8);
    options.SlidingExpiration = true;
    options.Events = new CookieAuthenticationEvents
    {
        OnValidatePrincipal = async context =>
        {
            var devTcClaim = context.Principal?.FindFirst("DeveloperTC")?.Value;
            var stampClaim = context.Principal?.FindFirst("SecurityStamp")?.Value;

            if (!decimal.TryParse(devTcClaim, out var devTc) || !Guid.TryParse(stampClaim, out var stamp))
            {
                context.RejectPrincipal();
                await context.HttpContext.SignOutAsync("SupportDevCookie");
                return;
            }

            var supportService = context.HttpContext.RequestServices.GetService<ISupportService>();
            if (supportService == null || !await supportService.ValidateDeveloperStampAsync(devTc, stamp))
            {
                // Immediately revoke cookie on deactivation or password reset
                context.RejectPrincipal();
                await context.HttpContext.SignOutAsync("SupportDevCookie");
            }
        }
    };
});

            return services;
        }

        public static WebApplication UseAppVirtualPath(this WebApplication app, IConfiguration configuration)
        {
            var configuredVirtualPath = configuration["ApplicationSettings:VirtualPath"]
                ?? configuration["VirtualPath"]
                ?? configuration["PathBase"];

            if (!string.IsNullOrWhiteSpace(configuredVirtualPath))
                app.UsePathBase("/" + configuredVirtualPath.Trim().Trim('/'));

            app.Use((context, next) =>
            {
                var path = context.Request.Path;

                if (!string.IsNullOrWhiteSpace(configuredVirtualPath))
                {
                    var normalizedSegment = "/" + configuredVirtualPath.Trim().Trim('/');
                    if (path.StartsWithSegments(normalizedSegment, StringComparison.OrdinalIgnoreCase, out var remainingPath))
                    {
                        context.Request.PathBase = normalizedSegment;
                        context.Request.Path = remainingPath;
                        return next();
                    }
                }

                var forwardedPrefix = context.Request.Headers["X-Forwarded-Prefix"].FirstOrDefault();
                if (!string.IsNullOrWhiteSpace(forwardedPrefix))
                {
                    forwardedPrefix = "/" + forwardedPrefix.Trim().Trim('/');
                    context.Request.PathBase = forwardedPrefix;
                    if (context.Request.Path.StartsWithSegments(forwardedPrefix, StringComparison.OrdinalIgnoreCase, out var remaining))
                        context.Request.Path = remaining;

                    return next();
                }

                return next();
            });

            return app;
        }

        public static WebApplication UseAppDocumentStaticFiles(this WebApplication app)
        {
            var docInfoDir = Path.Combine(app.Environment.ContentRootPath, "DocumentInfo");
            if (!Directory.Exists(docInfoDir))
                Directory.CreateDirectory(docInfoDir);

            app.UseStaticFiles(new StaticFileOptions
            {
                FileProvider = new PhysicalFileProvider(docInfoDir),
                RequestPath = "/DocumentInfo"
            });

            return app;
        }
    }
}
