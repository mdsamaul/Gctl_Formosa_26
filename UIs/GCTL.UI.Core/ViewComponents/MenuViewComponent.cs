using Microsoft.AspNetCore.Mvc;
using GCTL.Core.ViewModels.Menu;
using GCTL.Service.Menu;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;

namespace GCTL.UI.Core.ViewComponents;

public class MenuViewComponent : ViewComponent
{
    private readonly IMenuService _menuService;
    private readonly IFavouriteMenuService _favouriteService;

    public MenuViewComponent(IMenuService menuService, IFavouriteMenuService favouriteService)
    {
        _menuService = menuService;
        _favouriteService = favouriteService;
    }

    public async Task<IViewComponentResult> InvokeAsync()
    {
        var menu = await _menuService.GetMenuTreeAsync() ?? new List<MenuDto>();
        var username = HttpContext?.User?.Identity?.Name;
        var favIds = !string.IsNullOrWhiteSpace(username)
            ? await _favouriteService.GetFavouriteMenuIdsAsync(username)
            : new HashSet<string>();

        var favLeaves = new List<MenuDto>();
        MarkFavouritesAndCollect(menu, favIds, favLeaves);

        ViewBag.FavouriteMenuItems = favLeaves;
        return View(menu);
    }

    private static void MarkFavouritesAndCollect(IEnumerable<MenuDto> nodes, HashSet<string> favIds, List<MenuDto> favLeaves)
    {
        if (nodes == null) return;
        foreach (var node in nodes)
        {
            if (node.Children != null && node.Children.Any())
            {
                node.IsFavourite = false;
                MarkFavouritesAndCollect(node.Children, favIds, favLeaves);
            }
            else if (!string.IsNullOrWhiteSpace(node.MenuId) && favIds.Contains(node.MenuId))
            {
                node.IsFavourite = true;
                favLeaves.Add(node);
            }
        }
    }
}
