using System.Data;
using GCTL.Service.OFServices.OFRShared;

namespace GCTL.Service.OFRAdjustApproval
{
    public class OFRAdjustApprovalService : OfrScreenService, IOFRAdjustApproval
    {
        public OFRAdjustApprovalService(IDbConnection db) : base(db, "ADJUST")
        {
        }
    }
}
