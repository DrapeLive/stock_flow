using System.Diagnostics;

namespace StockFlowTallyAgent.Infrastructure.Http;

// A scoped read observation is diagnostic evidence. It does not replace an
// approved publication runtime or any invoice execution/readback authority.
internal sealed record ProviderCompatibilityEvidence(
    CompanyXmlObservation Company, int Groups, int Ledgers, int VoucherTypes, long ElapsedMilliseconds);

public partial class XmlTallyDataSource
{
    internal async Task<ProviderCompatibilityEvidence> ObserveProviderCompatibilityAsync(
        string endpoint, string name, Guid company, string directory, DateOnly? booksFrom,
        DateOnly? startingFrom, Action verifyRuntime, CancellationToken ct)
    {
        var stopwatch = Stopwatch.StartNew();
        verifyRuntime();
        await RequireSingleOpenCompany();
        var identity = await ReadExactCompany();
        var currency = await VerifyCompanyCurrencyAsync(endpoint, name, identity, ct);
        verifyRuntime();
        var counts = ReadMasterStatistics(await ReadStatisticsAsync(endpoint, name, ct), ["Groups", "Ledgers", "Voucher Types"]);
        await RequireSingleOpenCompany();
        if (await ReadExactCompany() != identity)
            throw new InvalidDataException("The Tally company changed during compatibility verification.");
        verifyRuntime();
        return new ProviderCompatibilityEvidence(currency, counts["Groups"], counts["Ledgers"], counts["Voucher Types"],
            stopwatch.ElapsedMilliseconds);

        async Task RequireSingleOpenCompany()
        {
            var open = await DiscoverCompaniesAsync(endpoint, ct);
            if (open.Count != 1 || open[0].Guid != company || open[0].Company != name)
                throw new AmbiguousTallyCompanyException();
        }

        async Task<CompanyXmlObservation> ReadExactCompany()
        {
            var result = await ObserveCompanyCoreAsync(endpoint, name, ct,
                includeBooksFrom: true, includeFiscal: true, includeCurrency: true);
            if (result.Guid != company || result.Company != name || result.CompanyNumber != Path.GetFileName(directory)
                || result.BooksFrom is null || result.StartingFrom is null
                || (booksFrom.HasValue && booksFrom != result.BooksFrom)
                || (startingFrom.HasValue && startingFrom != result.StartingFrom))
                throw new InvalidDataException("The company identity, exact folder or fiscal dates differ from the enrolled source.");
            return result;
        }
    }
}
