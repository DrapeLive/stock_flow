using System.Net;
using System.Net.Http;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Http;
using StockFlowTallyAgent.Infrastructure.Sync;

namespace StockFlowTallyAgent.Tests;

public class LocalTallyDiscoveryTests
{
    public LocalTallyDiscoveryTests() => XmlTallyDataSource.ResetTestEndpoints();

    [Fact]
    public void ASharedGuidNeverConfirmsAnotherNameAgainstExistingCredentials()
    {
        var nativeGuid = Guid.NewGuid();
        var settings = new ConnectionSettings
        {
            PairedCompanyIdentifier = nativeGuid.ToString("D"),
            TallyCompanyIdentifier = nativeGuid.ToString("D"),
            CompanyName = "September copy",
            RegisteredCompanyName = "Registered company",
        };
        var original = new LocalTallyCompany("Registered company", nativeGuid, "http://127.0.0.1:9000");
        var copy = original with { Name = "September copy" };
        Assert.True(ConnectorSetup.IsApprovedSelection(settings, original));
        Assert.False(ConnectorSetup.IsApprovedSelection(settings, copy));
        Assert.Equal(ConnectorSetup.SourceReviewRequired, Assert.Throws<InvalidOperationException>(
            () => ConnectorSetup.RequireApprovedSelection(settings, copy)).Message);
    }

    [Fact]
    public async Task MissingTallyDoesNotProbeThePreviousPort()
    {
        var result = await LocalTallyDiscovery.ProbeAsync(new([], [], [], [], []), "http://127.0.0.1:9000", null, null,
            _ => throw new InvalidOperationException("No Tally-owned port can be probed."), default);
        Assert.Empty(result.Companies);
    }

    [Fact]
    public async Task RediscoveryFindsTheExactCompanyOnAChangedPortAndRejectsUnavailableListener()
    {
        var company = Guid.NewGuid();
        var sameName = Guid.NewGuid();
        var opened = new List<string>();
        var inventory = new LocalTallyInventory(["Fixture32", "Fixture64"], ["tally (x86)", "tally (x64)"],
            ["http://127.0.0.1:9301", "http://127.0.0.1:9302", "http://127.0.0.1:9303"], [], []);
        var result = await LocalTallyDiscovery.ProbeAsync(inventory, "http://127.0.0.1:9000", company, "Fixture",
            endpoint =>
            {
                opened.Add(endpoint);
                return new HttpClient(new DiscoveryHandler(endpoint.EndsWith(":9301", StringComparison.Ordinal) ? null
                    : CompanyXml(endpoint.EndsWith(":9302", StringComparison.Ordinal) ? sameName : company)));
            }, default);

        Assert.Equal(inventory.Endpoints, opened);
        Assert.Equal(2, result.Companies.Count);
        Assert.Equal("http://127.0.0.1:9303", Assert.Single(result.Companies.Where(row => row.Id == company)).Endpoint);
        Assert.Equal(2, result.Companies.Select(row => row.Label).Distinct().Count());
    }

    [Fact]
    public async Task RediscoveryUsesOneRequestWhenTheApprovedCompanyIsOpen()
    {
        var expected = Guid.NewGuid();
        var requestCount = 0;
        var inventory = new LocalTallyInventory([], ["tally (x64)"], ["http://127.0.0.1:9000"], [], []);
        var result = await LocalTallyDiscovery.ProbeAsync(inventory, "http://127.0.0.1:9000", expected, "Fixture",
            _ => new HttpClient(new DiscoveryHandler(CompanyXml(expected), () => requestCount++)), default);

        Assert.Equal(expected, Assert.Single(result.Companies).Id);
        Assert.Equal(1, requestCount);
    }

    [Fact]
    public async Task ManualDiscoveryListsAdditionalCompaniesAlongsideThePairedCompany()
    {
        var paired = Guid.NewGuid();
        var second = Guid.NewGuid();
        var endpoint = "http://127.0.0.1:9307";
        var inventory = new LocalTallyInventory([], [], [endpoint], [], []);
        var reads = 0;
        var listing = $"<ENVELOPE><COMPANY><NAME>Fixture</NAME><GUID>{paired:D}</GUID></COMPANY>"
            + $"<COMPANY><NAME>Other company</NAME><GUID>{second:D}</GUID></COMPANY></ENVELOPE>";
        var result = await LocalTallyDiscovery.ProbeAsync(inventory, endpoint, paired, "Fixture",
            _ => new HttpClient(new DiscoveryHandler(listing, () => reads++)), default, includeOtherCompanies: true);

        Assert.Equal(new[] { paired, second }.Order(), result.Companies.Select(row => row.Id).Order());
        Assert.Equal(1, reads);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task DiscoveryReportsSharedCompanyIdentityAndRequiresOneCopyOpen(bool sameName)
    {
        var company = Guid.NewGuid();
        var endpoint = "http://127.0.0.1:9310";
        var alias = "http://[::1]:9310";
        var inventory = new LocalTallyInventory([], [], [endpoint, alias], [], []);
        var secondName = sameName ? "Fixture" : "September copy";
        var rows = $"<ENVELOPE><COMPANY><NAME>Fixture</NAME><GUID>{company:D}</GUID></COMPANY>"
            + $"<COMPANY><NAME>{secondName}</NAME><GUID>{company:D}</GUID></COMPANY></ENVELOPE>";
        var opened = new List<string>();

        var ambiguous = await LocalTallyDiscovery.ProbeAsync(inventory, endpoint, null, null, url =>
        {
            opened.Add(url);
            return new HttpClient(new DiscoveryHandler(rows));
        }, default, includeOtherCompanies: true);

        Assert.True(ambiguous.HasAmbiguousCompany);
        Assert.Empty(ambiguous.Companies);
        Assert.Equal(endpoint, Assert.Single(opened));
        Assert.False(XmlTallyDataSource.IsProviderHeld(endpoint));

        var resolved = await LocalTallyDiscovery.ProbeAsync(inventory, endpoint, company, "Fixture",
            _ => new HttpClient(new DiscoveryHandler(CompanyXml(company))), default, includeOtherCompanies: true);
        Assert.False(resolved.HasAmbiguousCompany);
        Assert.Equal(company, Assert.Single(resolved.Companies).Id);
    }

    [Fact]
    public async Task AClonedCompanyDoesNotHideAnUnrelatedCompanyOnTheSameListener()
    {
        var copy = Guid.NewGuid();
        var independent = Guid.NewGuid();
        const string endpoint = "http://127.0.0.1:9308";
        var both = $"<ENVELOPE><COMPANY><NAME>Fixture</NAME><GUID>{copy:D}</GUID></COMPANY>"
            + $"<COMPANY><NAME>Restored fixture</NAME><GUID>{copy:D}</GUID></COMPANY>"
            + $"<COMPANY><NAME>Independent</NAME><GUID>{independent:D}</GUID></COMPANY></ENVELOPE>";
        var result = await LocalTallyDiscovery.ProbeAsync(new([], [], [endpoint], [], []), endpoint, copy, "Fixture",
            _ => new HttpClient(new DiscoveryHandler(both)), default, includeOtherCompanies: true);

        Assert.True(result.HasAmbiguousCompany);
        Assert.Equal(independent, Assert.Single(result.Companies).Id);
    }

    [Fact]
    public void SeveralOpenCompaniesRequireBothAUniqueTargetAndCompanyOwnedMasters()
    {
        var target = Guid.NewGuid();
        var other = Guid.NewGuid();
        var selected = new CompanyXmlObservation(target, "Fixture", "digest");
        var independent = new CompanyXmlObservation(other, "Independent", "digest");
        XmlTallyDataSource.RequireUnambiguousOpenCompany([selected, independent], selected.Company, target);
        XmlTallyDataSource.RequireCompanyOwnedInitialMasterIdentities(target, [$"{target:D}-00000001"]);
        Assert.Throws<AmbiguousTallyCompanyException>(() => XmlTallyDataSource.RequireUnambiguousOpenCompany(
            [selected, independent with { Company = "FIXTURE" }], selected.Company, target));
        Assert.Throws<AmbiguousTallyCompanyException>(() => XmlTallyDataSource.RequireUnambiguousOpenCompany(
            [selected, independent with { Guid = target }], selected.Company, target));
        Assert.Throws<AmbiguousTallyCompanyException>(() => XmlTallyDataSource.RequireCompanyOwnedInitialMasterIdentities(
            target, [$"{target:D}-00000001", $"{other:D}-00000002"]));
        Assert.Throws<AmbiguousTallyCompanyException>(() => XmlTallyDataSource.RequireCompanyOwnedInitialMasterIdentities(
            target, [other.ToString("D")]));
    }

    [Fact]
    public async Task AnotherOpenCompanyCannotReplaceAClosedCompany()
    {
        var expected = Guid.NewGuid();
        var other = Guid.NewGuid();
        var inventory = new LocalTallyInventory([], ["tally (x64)"], ["http://127.0.0.1:9000"], [], []);
        var observed = await LocalTallyDiscovery.ProbeAsync(inventory, "http://127.0.0.1:9000", expected, "Fixture",
            _ => new HttpClient(new DiscoveryHandler(CompanyXml(other))), default);
        Assert.DoesNotContain(observed.Companies, row => row.Id == expected);
        Assert.Equal(other, Assert.Single(observed.Companies).Id);
    }

    [Fact]
    public async Task RediscoveryListsTheOpenCompanyWhenThePairedNameIsAbsent()
    {
        var other = Guid.NewGuid();
        var endpoint = "http://127.0.0.1:9304";
        var inventory = new LocalTallyInventory([], [], [endpoint], [], []);
        var requests = 0;
        var observed = await LocalTallyDiscovery.ProbeAsync(inventory, null, Guid.NewGuid(), "Paired company",
            _ => new HttpClient(new DiscoveryHandler(CompanyXml(other), () => requests++)), default);

        Assert.Equal(2, requests);
        Assert.Equal(other, Assert.Single(observed.Companies).Id);
        Assert.False(XmlTallyDataSource.IsProviderHeld(endpoint));
    }

    [Fact]
    public async Task DiscoveryRecoveryRequiresExactPairedCompanyAndKeepsItAvailableForManualSelection()
    {
        var paired = Guid.NewGuid();
        var endpoint = "http://127.0.0.1:9305";
        var alias = "http://[::1]:9305";
        var inventory = new LocalTallyInventory([], [], [endpoint, alias], [], []);
        var requests = 0;
        var blocked = await LocalTallyDiscovery.ProbeAsync(inventory, null, paired, "Fixture",
            _ => new HttpClient(new DiscoveryHandler(null, () => requests++)), default);
        Assert.Empty(blocked.Companies);
        Assert.Equal(1, requests);
        Assert.Equal(endpoint, LocalTallyDiscovery.FindHeldEndpoint(inventory.Endpoints, null));

        await Assert.ThrowsAsync<Core.Interfaces.CompanyMismatchException>(() => LocalTallyDiscovery.RecoverCompanyAsync(
            endpoint, "Fixture", paired, _ => new HttpClient(new DiscoveryHandler(CompanyXml(Guid.NewGuid()))), default));
        Assert.True(XmlTallyDataSource.IsProviderHeld(endpoint));

        var company = await LocalTallyDiscovery.RecoverCompanyAsync(endpoint, "Fixture", paired,
            _ => new HttpClient(new DiscoveryHandler(CompanyXml(paired))), default);
        Assert.Equal(new LocalTallyCompany("Fixture", paired, endpoint), company);
        Assert.False(XmlTallyDataSource.IsProviderHeld(alias));
    }

    private static string CompanyXml(Guid identity) =>
        $"<ENVELOPE><COMPANY><NAME>Fixture</NAME><GUID>{identity:D}</GUID></COMPANY></ENVELOPE>";

    private sealed class DiscoveryHandler(string? xml, Action? requested = null) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            requested?.Invoke();
            if (xml is null) throw new HttpRequestException("Fixture listener unavailable");
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(xml) });
        }
    }
}
