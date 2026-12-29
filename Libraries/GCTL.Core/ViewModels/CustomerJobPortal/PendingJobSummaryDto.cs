namespace GCTL.Core.ViewModels.CustomerJobPortal
{
    public class PendingJobSummaryDto
    {
        public int TotalJobs { get; set; }
        public int PendingJobs { get; set; }
        public int InTransitJobs { get; set; }
        public int DeliveredJobs { get; set; }
        public double PendingPercentage => TotalJobs > 0 ? Math.Round(PendingJobs * 100.0 / TotalJobs, 1) : 0;
        public double InTransitPercentage => TotalJobs > 0 ? Math.Round(InTransitJobs * 100.0 / TotalJobs, 1) : 0;
        public double DeliveredPercentage => TotalJobs > 0 ? Math.Round(DeliveredJobs * 100.0 / TotalJobs, 1) : 0;
    }
}
