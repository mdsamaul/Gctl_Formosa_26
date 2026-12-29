using System.Collections.Generic;
using System.Threading.Tasks;

namespace GCTL.Service.Menu;

public interface IFavouriteMenuService
{
    Task<HashSet<string>> GetFavouriteMenuIdsAsync(string username);
    Task<bool> ToggleFavouriteAsync(string username, string menuId);
}
