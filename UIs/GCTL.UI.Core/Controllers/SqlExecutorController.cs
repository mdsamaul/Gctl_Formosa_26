using GCTL.Core.Helpers;
using GCTL.Core.ViewModels;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Data.SqlClient;
using System.Data;
using System.Diagnostics;
using System.Text.RegularExpressions;

namespace GCTL.UI.Core.Controllers
{
    [Authorize]
    public class SqlExecutorController : BaseController
    {
        private readonly IConfiguration _configuration;
        private readonly IWebHostEnvironment _env;
        private const int MaxRowsPerResultSet = 500;

        public SqlExecutorController(IConfiguration configuration, IWebHostEnvironment env)
        {
            _configuration = configuration;
            _env = env;
        }

        private bool IsAuthorizedAdmin()
        {
            if (LoginInfo == null) return false;
            return LoginInfo.Role == DefaultRoles.Admin
                || string.Equals(LoginInfo.Username, "admin", StringComparison.OrdinalIgnoreCase);
        }

        private string GetConnectionString()
        {
            return _configuration.GetConnectionString("connection")
                ?? throw new InvalidOperationException("Connection string 'connection' not found.");
        }

        public IActionResult Index()
        {
            if (!IsAuthorizedAdmin())
            {
                return RedirectToAction("Login", "Accounts");
            }

            var model = new BaseViewModel
            {
                PageTitle = "SQL Executor",
                Breadcrumb = "SQL Executor",
                PageUrl = Url.Action(nameof(Index)) ?? "/SqlExecutor"
            };

            return View(model);
        }

        [HttpGet]
        public async Task<IActionResult> GetDatabaseObjects()
        {
            if (!IsAuthorizedAdmin())
                return Forbid();

            try
            {
                var tables = new List<object>();
                var views = new List<object>();
                var procedures = new List<object>();
                var functions = new List<object>();

                using var conn = new SqlConnection(GetConnectionString());
                await conn.OpenAsync();

                const string sql = @"
                    SELECT TABLE_SCHEMA AS [Schema], TABLE_NAME AS [Name], TABLE_TYPE AS [Type]
                    FROM INFORMATION_SCHEMA.TABLES
                    ORDER BY TABLE_SCHEMA, TABLE_NAME;

                    SELECT SPECIFIC_SCHEMA AS [Schema], SPECIFIC_NAME AS [Name], ROUTINE_TYPE AS [RoutineType]
                    FROM INFORMATION_SCHEMA.ROUTINES
                    WHERE ROUTINE_TYPE IN ('PROCEDURE', 'FUNCTION')
                    ORDER BY SPECIFIC_SCHEMA, SPECIFIC_NAME;";

                using var cmd = new SqlCommand(sql, conn);
                using var reader = await cmd.ExecuteReaderAsync();

                while (await reader.ReadAsync())
                {
                    var schema = reader.GetString(0);
                    var name = reader.GetString(1);
                    var type = reader.GetString(2);
                    var item = new { schema, name, fullName = $"[{schema}].[{name}]" };
                    if (string.Equals(type, "VIEW", StringComparison.OrdinalIgnoreCase))
                        views.Add(item);
                    else
                        tables.Add(item);
                }

                if (await reader.NextResultAsync())
                {
                    while (await reader.ReadAsync())
                    {
                        var schema = reader.GetString(0);
                        var name = reader.GetString(1);
                        var routineType = reader.GetString(2);
                        var item = new { schema, name, fullName = $"[{schema}].[{name}]" };
                        if (string.Equals(routineType, "FUNCTION", StringComparison.OrdinalIgnoreCase))
                            functions.Add(item);
                        else
                            procedures.Add(item);
                    }
                }

                return Json(new { isSuccess = true, tables, views, procedures, functions });
            }
            catch (Exception ex)
            {
                return Json(new { isSuccess = false, message = ex.Message });
            }
        }

        [HttpGet]
        public async Task<IActionResult> GetAllColumns()
        {
            if (!IsAuthorizedAdmin())
                return Forbid();

            try
            {
                var columnsByTable = new Dictionary<string, List<string>>(StringComparer.OrdinalIgnoreCase);
                using var conn = new SqlConnection(GetConnectionString());
                await conn.OpenAsync();

                const string sql = @"
                    SELECT s.name AS [Schema], o.name AS [TableName], c.name AS [ColumnName]
                    FROM sys.columns c
                    INNER JOIN sys.objects o ON c.object_id = o.object_id
                    INNER JOIN sys.schemas s ON o.schema_id = s.schema_id
                    WHERE o.type IN ('U', 'V')
                    ORDER BY s.name, o.name, c.column_id;";

                using var cmd = new SqlCommand(sql, conn);
                using var reader = await cmd.ExecuteReaderAsync();
                while (await reader.ReadAsync())
                {
                    var key = reader.GetString(0) + "." + reader.GetString(1);
                    if (!columnsByTable.TryGetValue(key, out var list))
                    {
                        list = new List<string>();
                        columnsByTable[key] = list;
                    }
                    list.Add(reader.GetString(2));
                }

                return Json(new { isSuccess = true, columnsByTable });
            }
            catch (Exception ex)
            {
                return Json(new { isSuccess = false, message = ex.Message });
            }
        }

        [HttpGet]
        public async Task<IActionResult> GetScreensAndReports()
        {
            if (!IsAuthorizedAdmin())
                return Forbid();

            try
            {
                var allMenus = new List<(string MenuId, string ParentId, string Title, string ControllerName, string ViewName, string TableName)>();
                using var conn = new SqlConnection(GetConnectionString());
                await conn.OpenAsync();

                const string sql = @"
                    SELECT MenuId, ISNULL(ParentId, '') AS ParentId, Title, ISNULL(ControllerName, '') AS ControllerName, ISNULL(ViewName, '') AS ViewName, ISNULL(TableName, '') AS TableName
                    FROM Core_MenuTab
                    WHERE IsActive = 1
                    ORDER BY Title";

                using var cmd = new SqlCommand(sql, conn);
                using var reader = await cmd.ExecuteReaderAsync();
                while (await reader.ReadAsync())
                {
                    allMenus.Add((
                        reader.IsDBNull(0) ? string.Empty : reader.GetString(0).Trim(),
                        reader.IsDBNull(1) ? string.Empty : reader.GetString(1).Trim(),
                        reader.IsDBNull(2) ? string.Empty : reader.GetString(2).Trim(),
                        reader.IsDBNull(3) ? string.Empty : reader.GetString(3).Trim(),
                        reader.IsDBNull(4) ? string.Empty : reader.GetString(4).Trim(),
                        reader.IsDBNull(5) ? string.Empty : reader.GetString(5).Trim()
                    ));
                }

                var byId = allMenus
                    .Where(m => !string.IsNullOrEmpty(m.MenuId))
                    .GroupBy(m => m.MenuId, StringComparer.OrdinalIgnoreCase)
                    .ToDictionary(g => g.Key, g => g.First(), StringComparer.OrdinalIgnoreCase);

                bool IsReportMenu((string MenuId, string ParentId, string Title, string ControllerName, string ViewName, string TableName) item)
                {
                    var pid = item.ParentId;
                    var guard = 0;
                    while (!string.IsNullOrEmpty(pid) && byId.TryGetValue(pid, out var parent) && guard++ < 10)
                    {
                        if (parent.Title.Contains("Report", StringComparison.OrdinalIgnoreCase))
                            return true;
                        pid = parent.ParentId;
                    }

                    return item.Title.Contains("Report", StringComparison.OrdinalIgnoreCase)
                        || item.ControllerName.Contains("Report", StringComparison.OrdinalIgnoreCase)
                        || item.ControllerName.Equals("BalanceSheet", StringComparison.OrdinalIgnoreCase)
                        || item.ControllerName.Equals("IncomeStatement", StringComparison.OrdinalIgnoreCase)
                        || item.ControllerName.Equals("TrialBalance", StringComparison.OrdinalIgnoreCase)
                        || item.ControllerName.Equals("CashFlow", StringComparison.OrdinalIgnoreCase)
                        || item.ControllerName.Equals("GeneralLedger", StringComparison.OrdinalIgnoreCase)
                        || item.ControllerName.Equals("JobWiseReconcileStatement", StringComparison.OrdinalIgnoreCase);
                }

                var screenGroups = new Dictionary<string, (string Title, HashSet<string> Controllers, HashSet<string> Tables)>(StringComparer.OrdinalIgnoreCase);
                var reportGroups = new Dictionary<string, (string Title, HashSet<string> Controllers, HashSet<string> Tables)>(StringComparer.OrdinalIgnoreCase);

                foreach (var m in allMenus.Where(x => !string.IsNullOrWhiteSpace(x.ControllerName)))
                {
                    var target = IsReportMenu(m) ? reportGroups : screenGroups;
                    if (!target.TryGetValue(m.Title, out var grp))
                    {
                        grp = (m.Title, new HashSet<string>(StringComparer.OrdinalIgnoreCase), new HashSet<string>(StringComparer.OrdinalIgnoreCase));
                        target[m.Title] = grp;
                    }
                    grp.Controllers.Add(m.ControllerName);
                    if (!string.IsNullOrWhiteSpace(m.TableName))
                        grp.Tables.Add(m.TableName);
                }

                var screens = screenGroups.Values
                    .OrderBy(g => g.Title, StringComparer.OrdinalIgnoreCase)
                    .Select(g => new
                    {
                        title = g.Title,
                        controllerName = string.Join(",", g.Controllers),
                        tableName = string.Join(",", g.Tables)
                    })
                    .ToList();

                var reports = reportGroups.Values
                    .OrderBy(g => g.Title, StringComparer.OrdinalIgnoreCase)
                    .Select(g => new
                    {
                        title = g.Title,
                        controllerName = string.Join(",", g.Controllers),
                        tableName = string.Join(",", g.Tables)
                    })
                    .ToList();

                return Json(new { isSuccess = true, screens, reports });
            }
            catch (Exception ex)
            {
                return Json(new { isSuccess = false, message = ex.Message });
            }
        }

        [HttpGet]
        public async Task<IActionResult> GetScreenObjects(string controllerName, string? tableName)
        {
            if (!IsAuthorizedAdmin())
                return Forbid();

            if (string.IsNullOrWhiteSpace(controllerName))
                return Json(new { isSuccess = false, message = "Controller name is required." });

            try
            {
                var allTables = new List<(string Schema, string Name)>();
                var allViews = new List<(string Schema, string Name)>();
                var allProcs = new List<(string Schema, string Name)>();
                var allFuncs = new List<(string Schema, string Name)>();

                using var conn = new SqlConnection(GetConnectionString());
                await conn.OpenAsync();

                const string objSql = @"
                    SELECT TABLE_SCHEMA, TABLE_NAME, TABLE_TYPE
                    FROM INFORMATION_SCHEMA.TABLES
                    ORDER BY TABLE_SCHEMA, TABLE_NAME;

                    SELECT SPECIFIC_SCHEMA, SPECIFIC_NAME, ROUTINE_TYPE
                    FROM INFORMATION_SCHEMA.ROUTINES
                    WHERE ROUTINE_TYPE IN ('PROCEDURE', 'FUNCTION')
                    ORDER BY SPECIFIC_SCHEMA, SPECIFIC_NAME;";

                using (var cmd = new SqlCommand(objSql, conn))
                using (var reader = await cmd.ExecuteReaderAsync())
                {
                    while (await reader.ReadAsync())
                    {
                        var s = reader.GetString(0);
                        var n = reader.GetString(1);
                        var t = reader.GetString(2);
                        if (string.Equals(t, "VIEW", StringComparison.OrdinalIgnoreCase))
                            allViews.Add((s, n));
                        else
                            allTables.Add((s, n));
                    }

                    if (await reader.NextResultAsync())
                    {
                        while (await reader.ReadAsync())
                        {
                            var s = reader.GetString(0);
                            var n = reader.GetString(1);
                            var rt = reader.GetString(2);
                            if (string.Equals(rt, "FUNCTION", StringComparison.OrdinalIgnoreCase))
                                allFuncs.Add((s, n));
                            else
                                allProcs.Add((s, n));
                        }
                    }
                }

                var matchedTableKeys = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                var matchedViewKeys = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                var matchedProcKeys = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                var matchedFuncKeys = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

                // 1. Direct TableName from Core_MenuTab
                if (!string.IsNullOrWhiteSpace(tableName))
                {
                    var parts = tableName.Split(new[] { ',', ';', ' ' }, StringSplitOptions.RemoveEmptyEntries);
                    foreach (var p in parts)
                    {
                        var clean = p.Trim().Trim('[', ']');
                        if (clean.Contains('.')) clean = clean.Split('.').Last();
                        foreach (var t in allTables)
                            if (string.Equals(t.Name, clean, StringComparison.OrdinalIgnoreCase))
                                matchedTableKeys.Add($"{t.Schema}.{t.Name}");
                        foreach (var v in allViews)
                            if (string.Equals(v.Name, clean, StringComparison.OrdinalIgnoreCase))
                                matchedViewKeys.Add($"{v.Schema}.{v.Name}");
                    }
                }

                // 2. Scan Controller(s) and injected Service source files if available
                var ctrlNames = controllerName.Split(new[] { ',' }, StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
                var combinedSource = new System.Text.StringBuilder();
                var controllersRoot = Path.Combine(_env.ContentRootPath, "Controllers");
                if (Directory.Exists(controllersRoot))
                {
                    var servicesRoot = Path.GetFullPath(Path.Combine(_env.ContentRootPath, "..", "..", "Libraries", "GCTL.Service"));
                    var allServiceFiles = Directory.Exists(servicesRoot)
                        ? Directory.GetFiles(servicesRoot, "*.cs", SearchOption.AllDirectories)
                        : Array.Empty<string>();
                    var loadedFiles = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

                    foreach (var singleCtrl in ctrlNames)
                    {
                        var ctrlFile = Directory.GetFiles(controllersRoot, $"{singleCtrl}Controller.cs", SearchOption.AllDirectories).FirstOrDefault();
                        if (ctrlFile == null) continue;

                        var ctrlText = await System.IO.File.ReadAllTextAsync(ctrlFile);
                        combinedSource.AppendLine(ctrlText);

                        var serviceMatches = Regex.Matches(ctrlText, @"\bI([A-Za-z0-9_]+?)(?:Service|Repository)\b");
                        foreach (Match m in serviceMatches)
                        {
                            var baseName = m.Groups[1].Value;
                            foreach (var sf in allServiceFiles)
                            {
                                var fn = Path.GetFileNameWithoutExtension(sf);
                                if (!loadedFiles.Contains(sf) &&
                                    (fn.Equals(baseName + "Service", StringComparison.OrdinalIgnoreCase) ||
                                     fn.Equals(baseName, StringComparison.OrdinalIgnoreCase) ||
                                     fn.StartsWith(baseName, StringComparison.OrdinalIgnoreCase)))
                                {
                                    loadedFiles.Add(sf);
                                    combinedSource.AppendLine(await System.IO.File.ReadAllTextAsync(sf));
                                }
                            }
                        }
                    }
                }

                var srcText = combinedSource.ToString();
                if (!string.IsNullOrEmpty(srcText))
                {
                    // Match Procedures & Functions referenced in Controller/Service
                    foreach (var p in allProcs)
                    {
                        if (Regex.IsMatch(srcText, $@"\b{Regex.Escape(p.Name)}\b", RegexOptions.IgnoreCase))
                        {
                            matchedProcKeys.Add($"{p.Schema}.{p.Name}");
                        }
                    }

                    foreach (var f in allFuncs)
                    {
                        if (Regex.IsMatch(srcText, $@"\b{Regex.Escape(f.Name)}\b", RegexOptions.IgnoreCase))
                        {
                            matchedFuncKeys.Add($"{f.Schema}.{f.Name}");
                        }
                    }

                    // Match Tables/Views referenced by SQL name or EF entity name (without underscores)
                    var repoEntities = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                    foreach (Match em in Regex.Matches(srcText, @"IRepository<\s*([A-Za-z0-9_]+)\s*>"))
                    {
                        repoEntities.Add(em.Groups[1].Value.Replace("_", ""));
                    }

                    foreach (var t in allTables)
                    {
                        var normTable = t.Name.Replace("_", "");
                        if (repoEntities.Contains(normTable) ||
                            Regex.IsMatch(srcText, $@"\b{Regex.Escape(t.Name)}\b", RegexOptions.IgnoreCase))
                        {
                            matchedTableKeys.Add($"{t.Schema}.{t.Name}");
                        }
                    }

                    foreach (var v in allViews)
                    {
                        var normView = v.Name.Replace("_", "");
                        if (repoEntities.Contains(normView) ||
                            Regex.IsMatch(srcText, $@"\b{Regex.Escape(v.Name)}\b", RegexOptions.IgnoreCase))
                        {
                            matchedViewKeys.Add($"{v.Schema}.{v.Name}");
                        }
                    }
                }

                // 3. Also pull Tables/Views referenced inside matched Stored Procedures via sys.sql_expression_dependencies
                if (matchedProcKeys.Count > 0)
                {
                    const string depSql = @"
                        SELECT DISTINCT
                            ISNULL(referenced_schema_name, 'dbo') AS RefSchema,
                            referenced_entity_name AS RefName
                        FROM sys.sql_expression_dependencies
                        WHERE referencing_id = OBJECT_ID(@ProcName)
                          AND referenced_entity_name IS NOT NULL;";

                    foreach (var procKey in matchedProcKeys.ToList())
                    {
                        var parts = procKey.Split('.');
                        var quotedProc = $"[{parts[0].Replace("]", "]]")}].[{parts[1].Replace("]", "]]")}]";
                        using var depCmd = new SqlCommand(depSql, conn);
                        depCmd.Parameters.AddWithValue("@ProcName", quotedProc);
                        using var depReader = await depCmd.ExecuteReaderAsync();
                        while (await depReader.ReadAsync())
                        {
                            var refSchema = depReader.GetString(0);
                            var refName = depReader.GetString(1);
                            if (allTables.Any(t => t.Name.Equals(refName, StringComparison.OrdinalIgnoreCase)))
                                matchedTableKeys.Add($"{refSchema}.{refName}");
                            else if (allViews.Any(v => v.Name.Equals(refName, StringComparison.OrdinalIgnoreCase)))
                                matchedViewKeys.Add($"{refSchema}.{refName}");
                            else if (allFuncs.Any(f => f.Name.Equals(refName, StringComparison.OrdinalIgnoreCase)))
                                matchedFuncKeys.Add($"{refSchema}.{refName}");
                        }
                    }
                }

                // 4. Name-based fallback if nothing matched yet
                if (matchedTableKeys.Count == 0 && matchedProcKeys.Count == 0 && matchedViewKeys.Count == 0)
                {
                    var normCtrl = Regex.Replace(controllerName, "(Controller|Entry|Info)$", "", RegexOptions.IgnoreCase).Replace("_", "");
                    if (normCtrl.Length >= 3)
                    {
                        foreach (var p in allProcs)
                            if (p.Name.Replace("_", "").Contains(normCtrl, StringComparison.OrdinalIgnoreCase))
                                matchedProcKeys.Add($"{p.Schema}.{p.Name}");
                        foreach (var t in allTables)
                            if (t.Name.Replace("_", "").Contains(normCtrl, StringComparison.OrdinalIgnoreCase))
                                matchedTableKeys.Add($"{t.Schema}.{t.Name}");
                        foreach (var v in allViews)
                            if (v.Name.Replace("_", "").Contains(normCtrl, StringComparison.OrdinalIgnoreCase))
                                matchedViewKeys.Add($"{v.Schema}.{v.Name}");
                    }
                }

                var tables = allTables
                    .Where(t => matchedTableKeys.Contains($"{t.Schema}.{t.Name}"))
                    .Select(t => new { schema = t.Schema, name = t.Name, fullName = $"[{t.Schema}].[{t.Name}]" })
                    .ToList();
                var views = allViews
                    .Where(v => matchedViewKeys.Contains($"{v.Schema}.{v.Name}"))
                    .Select(v => new { schema = v.Schema, name = v.Name, fullName = $"[{v.Schema}].[{v.Name}]" })
                    .ToList();
                var procedures = allProcs
                    .Where(p => matchedProcKeys.Contains($"{p.Schema}.{p.Name}"))
                    .Select(p => new { schema = p.Schema, name = p.Name, fullName = $"[{p.Schema}].[{p.Name}]" })
                    .ToList();
                var functions = allFuncs
                    .Where(f => matchedFuncKeys.Contains($"{f.Schema}.{f.Name}"))
                    .Select(f => new { schema = f.Schema, name = f.Name, fullName = $"[{f.Schema}].[{f.Name}]" })
                    .ToList();

                var indexes = await GetIndexesForTablesAsync(conn, matchedTableKeys);

                return Json(new { isSuccess = true, tables, views, procedures, functions, indexes });
            }
            catch (Exception ex)
            {
                return Json(new { isSuccess = false, message = ex.Message });
            }
        }

        [HttpGet]
        public async Task<IActionResult> GetTableIndexes(string schema, string name)
        {
            if (!IsAuthorizedAdmin())
                return Forbid();

            if (string.IsNullOrWhiteSpace(schema) || string.IsNullOrWhiteSpace(name))
                return Json(new { isSuccess = false, message = "Invalid table name." });

            try
            {
                using var conn = new SqlConnection(GetConnectionString());
                await conn.OpenAsync();
                var indexes = await GetIndexesForTablesAsync(conn, new[] { $"{schema}.{name}" });
                return Json(new { isSuccess = true, indexes });
            }
            catch (Exception ex)
            {
                return Json(new { isSuccess = false, message = ex.Message });
            }
        }

        private static async Task<List<object>> GetIndexesForTablesAsync(SqlConnection conn, IEnumerable<string> tableKeys)
        {
            var indexes = new List<object>();
            var keys = tableKeys.Where(k => !string.IsNullOrWhiteSpace(k)).Distinct(StringComparer.OrdinalIgnoreCase).ToList();
            if (keys.Count == 0)
                return indexes;

            const string idxSql = @"
                SELECT
                    s.name AS SchemaName,
                    t.name AS TableName,
                    i.name AS IndexName,
                    i.type_desc AS IndexType,
                    i.is_unique AS IsUnique,
                    i.is_primary_key AS IsPrimaryKey,
                    i.is_unique_constraint AS IsUniqueConstraint,
                    ISNULL(i.filter_definition, '') AS FilterDefinition,
                    ISNULL(ds.name, 'PRIMARY') AS FileGroupName,
                    ISNULL(STUFF((
                        SELECT ', ' + c.name + CASE WHEN ic.is_descending_key = 1 THEN ' DESC' ELSE '' END
                        FROM sys.index_columns ic
                        INNER JOIN sys.columns c ON ic.object_id = c.object_id AND ic.column_id = c.column_id
                        WHERE ic.object_id = i.object_id AND ic.index_id = i.index_id AND ic.is_included_column = 0
                        ORDER BY ic.key_ordinal
                        FOR XML PATH(''), TYPE
                    ).value('.', 'NVARCHAR(MAX)'), 1, 2, ''), '') AS KeyColumns,
                    ISNULL(STUFF((
                        SELECT ', ' + c.name
                        FROM sys.index_columns ic
                        INNER JOIN sys.columns c ON ic.object_id = c.object_id AND ic.column_id = c.column_id
                        WHERE ic.object_id = i.object_id AND ic.index_id = i.index_id AND ic.is_included_column = 1
                        ORDER BY ic.key_ordinal
                        FOR XML PATH(''), TYPE
                    ).value('.', 'NVARCHAR(MAX)'), 1, 2, ''), '') AS IncludedColumns
                FROM sys.indexes i
                INNER JOIN sys.tables t ON i.object_id = t.object_id
                INNER JOIN sys.schemas s ON t.schema_id = s.schema_id
                LEFT JOIN sys.data_spaces ds ON i.data_space_id = ds.data_space_id
                WHERE i.name IS NOT NULL
                  AND i.is_hypothetical = 0
                  AND (s.name + '.' + t.name) IN (SELECT value FROM STRING_SPLIT(@TableKeys, ','))
                ORDER BY s.name, t.name, i.is_primary_key DESC, i.name;";

            using var idxCmd = new SqlCommand(idxSql, conn);
            idxCmd.Parameters.AddWithValue("@TableKeys", string.Join(",", keys));
            using var idxReader = await idxCmd.ExecuteReaderAsync();
            while (await idxReader.ReadAsync())
            {
                indexes.Add(new
                {
                    table = idxReader.GetString(0) + "." + idxReader.GetString(1),
                    indexName = idxReader.GetString(2),
                    indexType = idxReader.GetString(3),
                    isUnique = idxReader.GetBoolean(4),
                    isPrimaryKey = idxReader.GetBoolean(5),
                    isUniqueConstraint = idxReader.GetBoolean(6),
                    filterDefinition = idxReader.GetString(7),
                    fileGroup = idxReader.GetString(8),
                    keyColumns = idxReader.GetString(9),
                    includedColumns = idxReader.GetString(10)
                });
            }

            return indexes;
        }

        [HttpGet]
        public async Task<IActionResult> GetObjectDefinition(string schema, string name, string type)
        {
            if (!IsAuthorizedAdmin())
                return Forbid();

            if (string.IsNullOrWhiteSpace(schema) || string.IsNullOrWhiteSpace(name))
                return Json(new { isSuccess = false, message = "Invalid object name." });

            try
            {
                using var conn = new SqlConnection(GetConnectionString());
                await conn.OpenAsync();

                var quotedName = $"[{schema.Replace("]", "]]")}].[{name.Replace("]", "]]")}]";

                if (string.Equals(type, "PROCEDURE", StringComparison.OrdinalIgnoreCase) ||
                    string.Equals(type, "VIEW", StringComparison.OrdinalIgnoreCase) ||
                    string.Equals(type, "FUNCTION", StringComparison.OrdinalIgnoreCase))
                {
                    using var cmd = new SqlCommand("SELECT OBJECT_DEFINITION(OBJECT_ID(@ObjName))", conn);
                    cmd.Parameters.AddWithValue("@ObjName", quotedName);
                    var def = await cmd.ExecuteScalarAsync() as string;
                    if (!string.IsNullOrEmpty(def))
                    {
                        if (string.Equals(type, "PROCEDURE", StringComparison.OrdinalIgnoreCase))
                        {
                            def = Regex.Replace(def, @"^\s*CREATE\s+(?:PROC|PROCEDURE)\b", "CREATE OR ALTER PROCEDURE", RegexOptions.IgnoreCase | RegexOptions.Multiline);
                        }
                        else if (string.Equals(type, "VIEW", StringComparison.OrdinalIgnoreCase))
                        {
                            def = Regex.Replace(def, @"^\s*CREATE\s+VIEW\b", "CREATE OR ALTER VIEW", RegexOptions.IgnoreCase | RegexOptions.Multiline);
                        }
                        else if (string.Equals(type, "FUNCTION", StringComparison.OrdinalIgnoreCase))
                        {
                            def = Regex.Replace(def, @"^\s*CREATE\s+FUNCTION\b", "CREATE OR ALTER FUNCTION", RegexOptions.IgnoreCase | RegexOptions.Multiline);
                        }
                    }
                    return Json(new { isSuccess = true, script = def ?? $"-- Definition not available for {quotedName}" });
                }

                // For tables: return column list comment + SELECT TOP 100
                const string colSql = @"
                    SELECT
                        COLUMN_NAME,
                        DATA_TYPE,
                        CHARACTER_MAXIMUM_LENGTH,
                        IS_NULLABLE,
                        ISNULL(COLUMNPROPERTY(OBJECT_ID(@ObjName), COLUMN_NAME, 'IsIdentity'), 0) AS IsIdentity
                    FROM INFORMATION_SCHEMA.COLUMNS
                    WHERE TABLE_SCHEMA = @Schema AND TABLE_NAME = @Name
                    ORDER BY ORDINAL_POSITION";

                using var colCmd = new SqlCommand(colSql, conn);
                colCmd.Parameters.AddWithValue("@Schema", schema);
                colCmd.Parameters.AddWithValue("@Name", name);
                colCmd.Parameters.AddWithValue("@ObjName", quotedName);

                var cols = new List<string>();
                var columnsMeta = new List<object>();
                using var reader = await colCmd.ExecuteReaderAsync();
                while (await reader.ReadAsync())
                {
                    var colName = reader.GetString(0);
                    var dataType = reader.GetString(1);
                    var maxLen = reader.IsDBNull(2) ? (int?)null : reader.GetInt32(2);
                    var nullable = reader.GetString(3) == "YES" ? "NULL" : "NOT NULL";
                    var isIdentity = reader.GetInt32(4) == 1;
                    var typeStr = maxLen.HasValue ? $"{dataType}({(maxLen == -1 ? "MAX" : maxLen.ToString())})" : dataType;
                    cols.Add($"--   {colName} ({typeStr}, {nullable}{(isIdentity ? ", IDENTITY" : "")})");
                    columnsMeta.Add(new { name = colName, dataType, isNullable = reader.GetString(3) == "YES", isIdentity });
                }

                var script = $"-- Table: {quotedName}\n{string.Join("\n", cols)}\n\nSELECT TOP 100 * FROM {quotedName};";
                return Json(new { isSuccess = true, script, columns = columnsMeta });
            }
            catch (Exception ex)
            {
                return Json(new { isSuccess = false, message = ex.Message });
            }
        }

        [HttpGet]
        public async Task<IActionResult> GetProcedureParameters(string schema, string name)
        {
            if (!IsAuthorizedAdmin())
                return Forbid();

            if (string.IsNullOrWhiteSpace(schema) || string.IsNullOrWhiteSpace(name))
                return Json(new { isSuccess = false, message = "Invalid procedure name." });

            try
            {
                using var conn = new SqlConnection(GetConnectionString());
                await conn.OpenAsync();

                const string sql = @"
                    SELECT OBJECT_DEFINITION(OBJECT_ID(@ObjName)) AS Definition;

                    SELECT 
                        p.name AS ParameterName,
                        t.name AS DataType,
                        p.max_length AS MaxLength,
                        p.is_output AS IsOutput,
                        p.has_default_value AS HasDefaultValue
                    FROM sys.parameters p
                    INNER JOIN sys.types t ON p.user_type_id = t.user_type_id
                    WHERE p.object_id = OBJECT_ID(@ObjName)
                    ORDER BY p.parameter_id";

                var quotedName = $"[{schema.Replace("]", "]]")}].[{name.Replace("]", "]]")}]";
                using var cmd = new SqlCommand(sql, conn);
                cmd.Parameters.AddWithValue("@ObjName", quotedName);

                string spDef = string.Empty;
                var parameters = new List<object>();
                using var reader = await cmd.ExecuteReaderAsync();
                if (await reader.ReadAsync() && !reader.IsDBNull(0))
                {
                    spDef = reader.GetString(0);
                }

                if (await reader.NextResultAsync())
                {
                    while (await reader.ReadAsync())
                    {
                        var pName = reader.GetString(0);
                        var dType = reader.GetString(1);
                        var isStringType = dType.Contains("char", StringComparison.OrdinalIgnoreCase)
                            || dType.Contains("text", StringComparison.OrdinalIgnoreCase);

                        bool expectsEmptyString = false;
                        if (isStringType && !string.IsNullOrEmpty(spDef))
                        {
                            var checksEmpty = Regex.IsMatch(spDef, $@"{Regex.Escape(pName)}\s*(=|<>|!=)\s*''", RegexOptions.IgnoreCase);
                            var checksNull = Regex.IsMatch(spDef, $@"{Regex.Escape(pName)}\s+IS\s+(NOT\s+)?NULL", RegexOptions.IgnoreCase);
                            expectsEmptyString = checksEmpty && !checksNull;
                        }

                        parameters.Add(new
                        {
                            name = pName,
                            dataType = dType,
                            maxLength = reader.GetInt16(2),
                            isOutput = reader.GetBoolean(3),
                            hasDefaultValue = reader.GetBoolean(4),
                            expectsEmptyString
                        });
                    }
                }

                return Json(new { isSuccess = true, parameters });
            }
            catch (Exception ex)
            {
                return Json(new { isSuccess = false, message = ex.Message });
            }
        }

        [HttpGet]
        public async Task<IActionResult> GetFilterLookups()
        {
            if (!IsAuthorizedAdmin())
                return Forbid();

            try
            {
                using var conn = new SqlConnection(GetConnectionString());
                await conn.OpenAsync();

                const string sql = @"
                    SELECT CustomerID AS Code, CustomerName AS Name FROM Sales_Customer ORDER BY CustomerName;
                    SELECT CompanyCode AS Code, CompanyName AS Name FROM Core_Company ORDER BY CompanyName;
                    SELECT BranchCode AS Code, BranchName AS Name FROM Core_Branch ORDER BY BranchName;
                    SELECT CustomerTypeID AS Code, CustomerType AS Name FROM Sales_Def_CustomerType ORDER BY CustomerType;
                    SELECT EmployeeID AS Code, LTRIM(RTRIM(ISNULL(FirstName, '') + ' ' + ISNULL(LastName, ''))) AS Name FROM HRM_Employee ORDER BY FirstName;
                    SELECT ExpenseTypeID AS Code, ExpenseType AS Name FROM CF_Def_ExpenseType ORDER BY ExpenseType;
                    SELECT PortNameId AS Code, PortName AS Name FROM Sales_Def_PortName ORDER BY PortName;
                    SELECT DISTINCT TOP 500 JobNo AS Code, JobNo AS Name FROM Sep_Documentation WHERE JobNo IS NOT NULL AND JobNo <> '' ORDER BY JobNo DESC;";

                using var cmd = new SqlCommand(sql, conn);
                using var reader = await cmd.ExecuteReaderAsync();

                async Task<List<object>> ReadListAsync()
                {
                    var list = new List<object>();
                    while (await reader.ReadAsync())
                    {
                        var code = reader.IsDBNull(0) ? string.Empty : reader.GetValue(0)?.ToString()?.Trim() ?? string.Empty;
                        var name = reader.IsDBNull(1) ? string.Empty : reader.GetValue(1)?.ToString()?.Trim() ?? string.Empty;
                        if (!string.IsNullOrEmpty(code))
                            list.Add(new { code, name });
                    }
                    return list;
                }

                var customers = await ReadListAsync();
                var companies = await reader.NextResultAsync() ? await ReadListAsync() : new List<object>();
                var branches = await reader.NextResultAsync() ? await ReadListAsync() : new List<object>();
                var customerTypes = await reader.NextResultAsync() ? await ReadListAsync() : new List<object>();
                var employees = await reader.NextResultAsync() ? await ReadListAsync() : new List<object>();
                var expenseTypes = await reader.NextResultAsync() ? await ReadListAsync() : new List<object>();
                var ports = await reader.NextResultAsync() ? await ReadListAsync() : new List<object>();
                var jobs = await reader.NextResultAsync() ? await ReadListAsync() : new List<object>();

                return Json(new
                {
                    isSuccess = true,
                    customers,
                    companies,
                    branches,
                    customerTypes,
                    employees,
                    expenseTypes,
                    ports,
                    jobs
                });
            }
            catch (Exception ex)
            {
                return Json(new { isSuccess = false, message = ex.Message });
            }
        }

        [HttpPost]
        public async Task<IActionResult> ExecuteSql([FromBody] SqlExecuteRequest request)
        {
            if (!IsAuthorizedAdmin())
                return Forbid();

            if (request == null || string.IsNullOrWhiteSpace(request.Sql))
                return Json(new { isSuccess = false, message = "Please enter a SQL command to execute." });

            return await ExecuteSqlBatchInternalAsync(request.Sql, null);
        }

        [HttpPost]
        public async Task<IActionResult> ExecuteSqlFiles([FromForm] List<IFormFile> files)
        {
            if (!IsAuthorizedAdmin())
                return Forbid();

            if (files == null || files.Count == 0)
                return Json(new { isSuccess = false, message = "Please select at least one .sql file." });

            var combined = new System.Text.StringBuilder();
            foreach (var file in files)
            {
                if (file.Length <= 0) continue;
                using var reader = new StreamReader(file.OpenReadStream());
                var content = await reader.ReadToEndAsync();
                if (!string.IsNullOrWhiteSpace(content))
                {
                    combined.AppendLine($"-- File: {file.FileName}");
                    combined.AppendLine(content);
                    combined.AppendLine("GO");
                }
            }

            if (combined.Length == 0)
                return Json(new { isSuccess = false, message = "Selected .sql file(s) are empty." });

            return await ExecuteSqlBatchInternalAsync(combined.ToString(), $"{files.Count} file(s)");
        }

        private async Task<IActionResult> ExecuteSqlBatchInternalAsync(string sqlText, string? sourceLabel)
        {
            var sw = Stopwatch.StartNew();
            var messages = new List<string>();
            var resultSets = new List<SqlResultSet>();

            if (!string.IsNullOrEmpty(sourceLabel))
            {
                messages.Add($"Executing {sourceLabel}...");
            }

            try
            {
                using var conn = new SqlConnection(GetConnectionString());
                conn.InfoMessage += (s, e) =>
                {
                    if (!string.IsNullOrWhiteSpace(e.Message))
                        messages.Add(e.Message);
                };

                await conn.OpenAsync();

                // Split batches by GO keyword on its own line (like SSMS)
                var batches = Regex.Split(
                    sqlText,
                    @"^\s*GO\s*(?:--.*)?$",
                    RegexOptions.Multiline | RegexOptions.IgnoreCase)
                    .Where(b => !string.IsNullOrWhiteSpace(b))
                    .ToList();

                int batchIndex = 0;
                foreach (var batch in batches)
                {
                    batchIndex++;
                    using var cmd = new SqlCommand(batch, conn)
                    {
                        CommandType = CommandType.Text,
                        CommandTimeout = 120
                    };

                    using var reader = await cmd.ExecuteReaderAsync();
                    do
                    {
                        if (reader.FieldCount > 0)
                        {
                            var rs = await ReadResultSetAsync(reader);
                            resultSets.Add(rs);
                            messages.Add($"Batch {batchIndex}: {rs.TotalRowsRead} row(s) returned{(rs.IsTruncated ? $" (showing first {MaxRowsPerResultSet})" : "")}.");
                        }
                    } while (await reader.NextResultAsync());

                    if (reader.RecordsAffected >= 0)
                    {
                        messages.Add($"Batch {batchIndex}: ({reader.RecordsAffected} row(s) affected)");
                    }
                }

                if (messages.Count == 0)
                {
                    messages.Add("Command(s) completed successfully.");
                }

                sw.Stop();
                return Json(new
                {
                    isSuccess = true,
                    elapsedMs = sw.ElapsedMilliseconds,
                    messages,
                    resultSets
                });
            }
            catch (SqlException sqlEx)
            {
                sw.Stop();
                messages.Add($"SQL Error (Line {sqlEx.LineNumber}, Number {sqlEx.Number}): {sqlEx.Message}");
                return Json(new
                {
                    isSuccess = false,
                    elapsedMs = sw.ElapsedMilliseconds,
                    message = sqlEx.Message,
                    messages,
                    resultSets
                });
            }
            catch (Exception ex)
            {
                sw.Stop();
                messages.Add($"Error: {ex.Message}");
                return Json(new
                {
                    isSuccess = false,
                    elapsedMs = sw.ElapsedMilliseconds,
                    message = ex.Message,
                    messages,
                    resultSets
                });
            }
        }

        [HttpPost]
        public async Task<IActionResult> ExecuteProcedure([FromBody] ProcedureExecuteRequest request)
        {
            if (!IsAuthorizedAdmin())
                return Forbid();

            if (request == null || string.IsNullOrWhiteSpace(request.Schema) || string.IsNullOrWhiteSpace(request.Name))
                return Json(new { isSuccess = false, message = "Please select a Stored Procedure." });

            var sw = Stopwatch.StartNew();
            var messages = new List<string>();
            var resultSets = new List<SqlResultSet>();

            try
            {
                using var conn = new SqlConnection(GetConnectionString());
                conn.InfoMessage += (s, e) =>
                {
                    if (!string.IsNullOrWhiteSpace(e.Message))
                        messages.Add(e.Message);
                };

                await conn.OpenAsync();

                // Match SSMS connection settings so SQL Server uses the fast SSMS execution plan
                using (var arithCmd = new SqlCommand("SET ARITHABORT ON;", conn))
                {
                    await arithCmd.ExecuteNonQueryAsync();
                }

                var quotedName = $"[{request.Schema.Replace("]", "]]")}].[{request.Name.Replace("]", "]]")}]";
                using var cmd = new SqlCommand(quotedName, conn)
                {
                    CommandType = CommandType.StoredProcedure,
                    CommandTimeout = 120
                };

                if (request.Parameters != null)
                {
                    string[] dateFormats = { "dd/MM/yyyy", "yyyy-MM-dd", "MM/dd/yyyy", "dd-MM-yyyy", "yyyy/MM/dd" };
                    foreach (var p in request.Parameters)
                    {
                        if (string.IsNullOrWhiteSpace(p.Name)) continue;
                        var paramName = p.Name.StartsWith("@") ? p.Name : "@" + p.Name;
                        var dtLower = (p.DataType ?? string.Empty).ToLowerInvariant();

                        var sqlParam = CreateTypedParameter(paramName, dtLower);
                        if (p.IsNull || p.Value == null)
                        {
                            sqlParam.Value = DBNull.Value;
                        }
                        else if ((dtLower == "date" || dtLower == "datetime" || dtLower == "datetime2" || dtLower == "smalldatetime") &&
                                 DateTime.TryParseExact(p.Value.Trim(), dateFormats, System.Globalization.CultureInfo.InvariantCulture, System.Globalization.DateTimeStyles.None, out var parsedDate))
                        {
                            sqlParam.Value = parsedDate;
                        }
                        else if (dtLower == "bit")
                        {
                            sqlParam.Value = p.Value == "1" || string.Equals(p.Value, "true", StringComparison.OrdinalIgnoreCase);
                        }
                        else if (dtLower == "int" && int.TryParse(p.Value.Trim(), out var intVal))
                        {
                            sqlParam.Value = intVal;
                        }
                        else if (dtLower == "bigint" && long.TryParse(p.Value.Trim(), out var longVal))
                        {
                            sqlParam.Value = longVal;
                        }
                        else if ((dtLower == "decimal" || dtLower == "numeric" || dtLower == "money") && decimal.TryParse(p.Value.Trim(), out var decVal))
                        {
                            sqlParam.Value = decVal;
                        }
                        else
                        {
                            sqlParam.Value = p.Value;
                        }

                        if (p.IsOutput)
                        {
                            sqlParam.Direction = ParameterDirection.InputOutput;
                            if (sqlParam.Size == 0) sqlParam.Size = 4000;
                        }
                        cmd.Parameters.Add(sqlParam);
                    }
                }

                var returnParam = cmd.Parameters.Add("@RETURN_VALUE", SqlDbType.Int);
                returnParam.Direction = ParameterDirection.ReturnValue;

                bool anyTruncated = false;
                using var reader = await cmd.ExecuteReaderAsync();
                do
                {
                    if (reader.FieldCount > 0)
                    {
                        var rs = await ReadResultSetAsync(reader);
                        if (rs.IsTruncated) anyTruncated = true;
                        resultSets.Add(rs);
                        messages.Add($"{rs.TotalRowsRead} row(s) returned{(rs.IsTruncated ? $" (showing first {MaxRowsPerResultSet})" : "")}.");
                    }
                } while (!anyTruncated && await reader.NextResultAsync());

                if (!anyTruncated && reader.RecordsAffected >= 0)
                {
                    messages.Add($"({reader.RecordsAffected} row(s) affected)");
                }

                if (anyTruncated)
                {
                    cmd.Cancel();
                }

                await reader.CloseAsync();

                var outputValues = new Dictionary<string, object?>();
                foreach (SqlParameter param in cmd.Parameters)
                {
                    if (param.Direction == ParameterDirection.Output ||
                        param.Direction == ParameterDirection.InputOutput ||
                        param.Direction == ParameterDirection.ReturnValue)
                    {
                        outputValues[param.ParameterName] = param.Value == DBNull.Value ? null : param.Value;
                    }
                }

                if (messages.Count == 0)
                    messages.Add("Stored procedure executed successfully.");

                sw.Stop();
                return Json(new
                {
                    isSuccess = true,
                    elapsedMs = sw.ElapsedMilliseconds,
                    messages,
                    resultSets,
                    outputValues
                });
            }
            catch (SqlException sqlEx)
            {
                sw.Stop();
                messages.Add($"SQL Error (Line {sqlEx.LineNumber}, Number {sqlEx.Number}): {sqlEx.Message}");
                return Json(new
                {
                    isSuccess = false,
                    elapsedMs = sw.ElapsedMilliseconds,
                    message = sqlEx.Message,
                    messages,
                    resultSets
                });
            }
            catch (Exception ex)
            {
                sw.Stop();
                messages.Add($"Error: {ex.Message}");
                return Json(new
                {
                    isSuccess = false,
                    elapsedMs = sw.ElapsedMilliseconds,
                    message = ex.Message,
                    messages,
                    resultSets
                });
            }
        }

        private static SqlParameter CreateTypedParameter(string paramName, string dtLower)
        {
            return dtLower switch
            {
                "varchar" => new SqlParameter(paramName, SqlDbType.VarChar, -1),
                "char" => new SqlParameter(paramName, SqlDbType.Char, 50),
                "text" => new SqlParameter(paramName, SqlDbType.Text),
                "nvarchar" => new SqlParameter(paramName, SqlDbType.NVarChar, -1),
                "nchar" => new SqlParameter(paramName, SqlDbType.NChar, 50),
                "ntext" => new SqlParameter(paramName, SqlDbType.NText),
                "date" => new SqlParameter(paramName, SqlDbType.Date),
                "datetime" => new SqlParameter(paramName, SqlDbType.DateTime),
                "datetime2" => new SqlParameter(paramName, SqlDbType.DateTime2),
                "smalldatetime" => new SqlParameter(paramName, SqlDbType.SmallDateTime),
                "bit" => new SqlParameter(paramName, SqlDbType.Bit),
                "int" => new SqlParameter(paramName, SqlDbType.Int),
                "bigint" => new SqlParameter(paramName, SqlDbType.BigInt),
                "decimal" or "numeric" => new SqlParameter(paramName, SqlDbType.Decimal),
                "money" => new SqlParameter(paramName, SqlDbType.Money),
                _ => new SqlParameter(paramName, SqlDbType.NVarChar, -1)
            };
        }

        private static async Task<SqlResultSet> ReadResultSetAsync(SqlDataReader reader)
        {
            int fieldCount = reader.FieldCount;
            var columns = new List<string>(fieldCount);
            for (int i = 0; i < fieldCount; i++)
            {
                var name = reader.GetName(i);
                columns.Add(string.IsNullOrEmpty(name) ? $"(No column name {i + 1})" : name);
            }

            var rows = new List<List<object?>>();
            int totalRead = 0;
            bool truncated = false;
            var valuesBuffer = new object[fieldCount];

            while (await reader.ReadAsync())
            {
                if (rows.Count >= MaxRowsPerResultSet)
                {
                    truncated = true;
                    break;
                }

                totalRead++;
                reader.GetValues(valuesBuffer);
                var row = new List<object?>(fieldCount);
                for (int i = 0; i < fieldCount; i++)
                {
                    var val = valuesBuffer[i];
                    if (val == null || val == DBNull.Value)
                    {
                        row.Add(null);
                    }
                    else if (val is DateTime dt)
                    {
                        row.Add(dt.ToString("yyyy-MM-dd HH:mm:ss"));
                    }
                    else if (val is byte[] bytes)
                    {
                        row.Add($"0x{BitConverter.ToString(bytes).Replace("-", "")}");
                    }
                    else
                    {
                        row.Add(val);
                    }
                }
                rows.Add(row);
            }

            return new SqlResultSet
            {
                Columns = columns,
                Rows = rows,
                TotalRowsRead = totalRead,
                IsTruncated = truncated
            };
        }
    }

    public class SqlExecuteRequest
    {
        public string Sql { get; set; } = string.Empty;
    }

    public class ProcedureExecuteRequest
    {
        public string Schema { get; set; } = "dbo";
        public string Name { get; set; } = string.Empty;
        public List<ProcedureParamInput> Parameters { get; set; } = new();
    }

    public class ProcedureParamInput
    {
        public string Name { get; set; } = string.Empty;
        public string? Value { get; set; }
        public string? DataType { get; set; }
        public bool IsNull { get; set; }
        public bool IsOutput { get; set; }
    }

    public class SqlResultSet
    {
        public List<string> Columns { get; set; } = new();
        public List<List<object?>> Rows { get; set; } = new();
        public int TotalRowsRead { get; set; }
        public bool IsTruncated { get; set; }
    }
}
