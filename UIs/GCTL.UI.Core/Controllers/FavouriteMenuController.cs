using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using GCTL.Core.ViewModels.Menu;
using GCTL.Service.Menu;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;

namespace GCTL.UI.Core.Controllers;

[Authorize]
public class FavouriteMenuController : BaseController
{
    private readonly IFavouriteMenuService _favouriteService;
    private readonly IMenuService _menuService;

    public FavouriteMenuController(IFavouriteMenuService favouriteService, IMenuService menuService)
    {
        _favouriteService = favouriteService;
        _menuService = menuService;
    }

    [HttpGet]
    public async Task<IActionResult> List()
    {
        var username = LoginInfo?.Username ?? User.Identity?.Name;
        if (string.IsNullOrWhiteSpace(username))
            return Ok(new List<FavouriteMenuItemDto>());

        var favIds = await _favouriteService.GetFavouriteMenuIdsAsync(username);
        var menuTree = await _menuService.GetMenuTreeAsync();
        var leaves = new List<MenuDto>();
        CollectLeaves(menuTree, leaves);

        var items = leaves
            .Where(m => !string.IsNullOrWhiteSpace(m.MenuId) && favIds.Contains(m.MenuId))
            .Select(m => new FavouriteMenuItemDto
            {
                MenuId = m.MenuId,
                Title = m.Title,
                ControllerName = m.ControllerName,
                ViewName = string.IsNullOrWhiteSpace(m.ViewName) ? "Index" : m.ViewName,
                Icon = m.Icon
            })
            .ToList();

        return Ok(items);
    }

    [HttpPost]
    public async Task<IActionResult> Toggle([FromBody] FavouriteMenuToggleRequest request)
    {
        var username = LoginInfo?.Username ?? User.Identity?.Name;
        if (string.IsNullOrWhiteSpace(username))
            return Unauthorized(new { success = false, message = "User not authenticated." });

        if (request == null || string.IsNullOrWhiteSpace(request.MenuId))
            return BadRequest(new { success = false, message = "MenuId is required." });

        try
        {
            var isFavourite = await _favouriteService.ToggleFavouriteAsync(username, request.MenuId);
            return Ok(new
            {
                success = true,
                menuId = request.MenuId.Trim(),
                isFavourite
            });
        }
        catch (Exception ex)
        {
            return StatusCode(500, new { success = false, message = ex.Message });
        }
    }

    private static void CollectLeaves(IEnumerable<MenuDto> nodes, List<MenuDto> leaves)
    {
        if (nodes == null) return;
        foreach (var node in nodes)
        {
            if (node.Children != null && node.Children.Any())
            {
                CollectLeaves(node.Children, leaves);
            }
            else
            {
                leaves.Add(node);
            }
        }
    }
}
