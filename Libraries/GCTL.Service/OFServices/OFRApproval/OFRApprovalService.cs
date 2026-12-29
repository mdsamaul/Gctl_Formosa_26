using System.Data;
using GCTL.Service.OFServices.OFRShared;

namespace GCTL.Service.OFRApproval
{
    public class OFRApprovalService : OfrScreenService, IOFRApproval
    {
        public OFRApprovalService(IDbConnection db) : base(db, "APPROVAL")
        {
        }
    }
}
