using System.Collections.Generic;

namespace GCTL.Core.ViewModels.CustomerJobPortal
{
    public class PendingJobPagedResultDto
    {
        public List<PendingJobItemDto> Items { get; set; } = new();
        public int TotalCount { get; set; }
        public int PageNumber { get; set; } = 1;
        public int PageSize { get; set; } = 10;
        public string Mode { get; set; } = "Air";
        public int TotalPages => PageSize > 0 ? (int)System.Math.Ceiling(TotalCount / (double)PageSize) : 0;
    }
}
