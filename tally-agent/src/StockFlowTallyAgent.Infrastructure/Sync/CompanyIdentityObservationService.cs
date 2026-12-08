using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Http;

namespace StockFlowTallyAgent.Infrastructure.Sync;

public sealed class CompanyIdentityObservationService(TallyBackendClient backend, XmlTallyDataSource tally)
{
    public async Task ProcessNextAsync(ConnectionSettings settings, CancellationToken ct = default)
    {
        var url = settings.TallyXmlUrl;
        if (string.IsNullOrWhiteSpace(url) || string.IsNullOrWhiteSpace(settings.AuthToken))
            return;
        CompanyIdentityChallenge? challenge;
        try { challenge = await backend.ReadIdentityChallengeAsync(settings, ct); }
        catch (System.Net.Http.HttpRequestException ex)
            when (settings.ManagedFleet && ex.StatusCode == System.Net.HttpStatusCode.Conflict)
        {
            return;
        }
        if (challenge is null)
            return;
        var result = await tally.ObserveCompanyAsync(url, challenge.CompanySelector, ct);
        await backend.ReportIdentityAsync(settings, challenge.Id, result, ct);
    }
}
