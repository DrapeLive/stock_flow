using System.Net;
using System.Net.Http;
using System.Xml.Linq;
using StockFlowTallyAgent.Infrastructure.Http;

namespace StockFlowTallyAgent.Tests;

public sealed class ProviderCompatibilityTests
{
    private const string Endpoint = "http://127.0.0.1:9347";
    private static readonly Guid Company = Guid.Parse("81fa6857-44d5-4b75-9e91-85762a0534a6");
    private static readonly DateOnly FinancialStart = new(2026, 4, 1);
    private static readonly string Directory = Path.Combine("isolated", "100005");

    public ProviderCompatibilityTests() => XmlTallyDataSource.ResetTestEndpoints();

    [Fact]
    public async Task ObservesScopedReadCapabilitiesWithoutRequiringAReleaseAllowlist()
    {
        var provider = new FakeProvider();
        using var client = new HttpClient(provider);
        var fences = 0;
        var evidence = await new XmlTallyDataSource(client).ObserveProviderCompatibilityAsync(Endpoint, "Fixture",
            Company, Directory, FinancialStart, FinancialStart, () => fences++, default);

        Assert.Equal(Company, evidence.Company.Guid);
        Assert.Equal("INR", evidence.Company.CurrencyCode);
        Assert.Equal((28, 42, 9), (evidence.Groups, evidence.Ledgers, evidence.VoucherTypes));
        Assert.Equal(5, provider.Requests);
        Assert.Equal(3, fences);
    }

    [Theory]
    [InlineData("multiple", 1)]
    [InlineData("folder", 2)]
    [InlineData("fiscal", 2)]
    [InlineData("statistics", 3)]
    [InlineData("identity changed", 5)]
    public async Task RejectsUnqualifiedCapabilitiesAndDoesNotFallBackToAnUnscopedRead(string scenario, int requests)
    {
        var provider = new FakeProvider(scenario);
        using var client = new HttpClient(provider);

        var error = await Record.ExceptionAsync(() => new XmlTallyDataSource(client).ObserveProviderCompatibilityAsync(
            Endpoint, "Fixture", Company, Directory, FinancialStart, FinancialStart, () => { }, default));

        Assert.True(error is InvalidDataException or AmbiguousTallyCompanyException);
        Assert.Equal(requests, provider.Requests);
    }

    [Theory]
    [InlineData(1, 0)]
    [InlineData(2, 2)]
    [InlineData(3, 5)]
    public async Task DoesNotRetainEvidenceAcrossProviderRestart(int failingFence, int requests)
    {
        var provider = new FakeProvider();
        using var client = new HttpClient(provider);
        var fences = 0;

        await Assert.ThrowsAsync<InvalidOperationException>(() =>
            new XmlTallyDataSource(client).ObserveProviderCompatibilityAsync(Endpoint, "Fixture", Company, Directory,
                FinancialStart, FinancialStart, () =>
                {
                    if (++fences == failingFence) throw new InvalidOperationException("Process was replaced.");
                }, default));

        Assert.Equal(requests, provider.Requests);
    }

    private sealed class FakeProvider(string? scenario = null) : HttpMessageHandler
    {
        internal int Requests { get; private set; }

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            Requests++;
            var parsed = XDocument.Parse(await request.Content!.ReadAsStringAsync(ct));
            var header = parsed.Root!.Element("HEADER")!;
            Assert.Equal(HttpMethod.Post, request.Method);
            Assert.Equal("Export", header.Element("TALLYREQUEST")?.Value);
            var company = $"<COMPANY><NAME>Fixture</NAME><GUID>{Company:D}</GUID></COMPANY>";
            var directory = scenario == "folder" || (scenario == "identity changed" && Requests == 5) ? "100004" : "100005";
            var fiscal = scenario == "fiscal" ? "20250401" : "20260401";
            var xml = header.Element("ID")?.Value switch
            {
                "StockFlowDiscovery" => $"<ENVELOPE>{company}"
                    + (scenario == "multiple" ? $"<COMPANY><NAME>Other</NAME><GUID>{Guid.NewGuid():D}</GUID></COMPANY>" : "")
                    + "</ENVELOPE>",
                "Fixture" => $"<ENVELOPE><COMPANY><NAME>Fixture</NAME><GUID>{Company:D}</GUID>"
                    + $"<COMPANYNUMBER>{directory}</COMPANYNUMBER><BOOKSFROM>20260401</BOOKSFROM><STARTINGFROM>{fiscal}</STARTINGFROM>"
                    + "<CURRENCYNAME>INR</CURRENCYNAME></COMPANY></ENVELOPE>",
                "Statistics" => scenario == "statistics" ? "<ENVELOPE><STATNAME>Ledgers</STATNAME></ENVELOPE>"
                    : "<ENVELOPE><STATNAME>Groups</STATNAME><STATVALUE>28</STATVALUE>"
                    + "<STATNAME>Ledgers</STATNAME><STATVALUE>42</STATVALUE>"
                    + "<STATNAME>Voucher Types</STATNAME><STATVALUE>9</STATVALUE></ENVELOPE>",
                _ => throw new InvalidOperationException("Unexpected provider probe."),
            };
            return new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(xml) };
        }
    }
}
