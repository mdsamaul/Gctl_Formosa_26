using GCTL.Framework.Extensions;
using GCTL.UI.Core.Extensions;
using GCTL.UI.Core.Filters;
using GCTL.UI.Core.Helpers;
using GCTL.UI.Core.Helpers.BackgroundServices;
using GCTL.UI.Core.Hubs;
using OfficeOpenXml;
using QuestPDF.Infrastructure;

var builder = WebApplication.CreateBuilder(args);

builder.AddAppLogging();
builder.Services.AddAppDataProtection(builder.Environment);

var rawConnectionString = builder.Configuration.GetConnectionString("connection")
    ?? throw new InvalidOperationException("Connection string 'connection' not found in appsettings.json.");
builder.Configuration["ConnectionStrings:connection"] = ConnectionEncryptor.DecryptConnectionString(rawConnectionString);

builder.Services.ConfigureContexts(builder.Configuration);
builder.Services.RegisterApplicationServices();
builder.Services.ReadConfigaration(builder.Configuration);

builder.Services.AddAppCookieAuthentication();
builder.Services.AddHostedService<StaleSessionSweepService>();
builder.Services.AddAutoMapper(AppDomain.CurrentDomain.GetAssemblies());
builder.Services.AddSignalR();

builder.Services.AddControllersWithViews(options => options.Filters.Add<BreadcrumbActionFilter>());
builder.Services.AddRazorPages();
builder.Services.AddEndpointsApiExplorer();
builder.Services.AddSwaggerGen();
builder.Services.AddHttpContextAccessor();
builder.Services.AddAppCachingAndSession();

QuestPDF.Settings.License = LicenseType.Community;
ExcelPackage.License.SetNonCommercialOrganization("GCTL");

var app = builder.Build();

ServiceLocator.ServiceProvider = app.Services;
app.UseAppVirtualPath(app.Configuration);

if (app.Environment.IsDevelopment())
{
    app.UseSwagger();
    app.UseSwaggerUI();
    app.UseDeveloperExceptionPage();
}
else
{
    app.UseExceptionHandler("/Home/Error");
    app.UseHsts();
}

app.UseStatusCodePagesWithReExecute("/Home/NotFoundPage", "?statusCode={0}");
app.UseStaticFiles();
app.UseAppDocumentStaticFiles();

app.UseRouting();
app.UseSession();
app.UseAuthentication();
app.UseAuthorization();

app.MapHub<NotificationHub>("/hubs/notifications");
app.MapHub<SupportChatHub>("/hubs/support");

app.MapControllerRoute(name: "default", pattern: "{controller=Home}/{action=Index}/{id?}");
app.MapRazorPages();

app.Run();
