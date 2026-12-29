using System;
using System.Collections.Generic;

namespace GCTL.Core.ViewModels.CustomerJobPortal
{
    public class PendingJobExportFilterItemDto
    {
        public string Label { get; set; } = string.Empty;
        public string Value { get; set; } = string.Empty;
    }

    public class PendingJobExportPreviewDto
    {
        public string ReportTitle { get; set; } = "Customer Job Portal - Pending Job Report";
        public string Format { get; set; } = "Excel";
        public string Mode { get; set; } = "Air";
        public string GeneratedAt { get; set; } = DateTime.Now.ToString("dd/MM/yyyy hh:mm tt");
        public int TotalRecords { get; set; }
        public List<PendingJobExportFilterItemDto> AppliedFilters { get; set; } = new();
        public List<PendingJobItemDto> PreviewRows { get; set; } = new();
    }
}
