using System;
using System.Collections.Generic;
using System.Data;
using System.Linq;
using System.Threading.Tasks;
using Dapper;
using Microsoft.Data.SqlClient;

namespace GCTL.Service.Menu;

public class FavouriteMenuService : IFavouriteMenuService
{
    private readonly IDbConnection _dbConnection;

    public FavouriteMenuService(IDbConnection dbConnection)
    {
        _dbConnection = dbConnection;
    }

    public async Task<HashSet<string>> GetFavouriteMenuIdsAsync(string username)
    {
        if (string.IsNullOrWhiteSpace(username))
            return new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        try
        {
            const string sql = @"
                SELECT MenuId
                FROM dbo.Core_UserFavouriteMenu WITH (NOLOCK)
                WHERE Username = @Username
                ORDER BY SortOrder, CreatedAt";

            var ids = await _dbConnection.QueryAsync<string>(sql, new { Username = username.Trim() });
            return new HashSet<string>(ids.Where(x => !string.IsNullOrWhiteSpace(x)), StringComparer.OrdinalIgnoreCase);
        }
        catch (SqlException ex) when (ex.Number == 208)
        {
            // Table not created yet — fail gracefully until SSMS script is executed
            return new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        }
    }

    public async Task<bool> ToggleFavouriteAsync(string username, string menuId)
    {
        if (string.IsNullOrWhiteSpace(username) || string.IsNullOrWhiteSpace(menuId))
            return false;

        var cleanUser = username.Trim();
        var cleanMenuId = menuId.Trim();

        const string checkSql = @"
            SELECT COUNT(1)
            FROM dbo.Core_UserFavouriteMenu
            WHERE Username = @Username AND MenuId = @MenuId";

        var exists = await _dbConnection.ExecuteScalarAsync<int>(checkSql, new { Username = cleanUser, MenuId = cleanMenuId });

        if (exists > 0)
        {
            const string deleteSql = @"
                DELETE FROM dbo.Core_UserFavouriteMenu
                WHERE Username = @Username AND MenuId = @MenuId";

            await _dbConnection.ExecuteAsync(deleteSql, new { Username = cleanUser, MenuId = cleanMenuId });
            return false; // Removed from favourites
        }

        const string insertSql = @"
            INSERT INTO dbo.Core_UserFavouriteMenu (Username, MenuId, SortOrder, CreatedAt)
            VALUES (
                @Username,
                @MenuId,
                ISNULL((SELECT MAX(SortOrder) + 1 FROM dbo.Core_UserFavouriteMenu WHERE Username = @Username), 1),
                GETDATE()
            )";

        await _dbConnection.ExecuteAsync(insertSql, new { Username = cleanUser, MenuId = cleanMenuId });
        return true; // Added to favourites
    }
}
