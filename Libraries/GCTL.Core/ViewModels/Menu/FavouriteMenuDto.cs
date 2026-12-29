using System;

namespace GCTL.Core.ViewModels.Menu;

public class FavouriteMenuToggleRequest
{
    public string MenuId { get; set; } = string.Empty;
}

public class FavouriteMenuItemDto
{
    public string MenuId { get; set; } = string.Empty;
    public string Title { get; set; } = string.Empty;
    public string ControllerName { get; set; } = string.Empty;
    public string ViewName { get; set; } = string.Empty;
    public string Icon { get; set; } = string.Empty;
    public int SortOrder { get; set; }
    public DateTime CreatedAt { get; set; }
}
