using System.Net;
using System.Net.Http;
using System.Text;
using System.Xml.Linq;
using StockFlowTallyAgent.Infrastructure.Http;
using StockFlowTallyAgent.Core.Interfaces;
using Xunit;

namespace StockFlowTallyAgent.Tests;

public class XmlStabilityTests
{
    private const string Url = "http://stability-test:9000";
    private const string Company = "<RESPONSE><COMPANY><NAME>Acme</NAME><GUID>company-guid</GUID></COMPANY></RESPONSE>";
    public XmlStabilityTests() => XmlTallyDataSource.ResetTestEndpoints();

    private sealed class Handler(
        Func<string, CancellationToken, Task<string>> reply, Func<string, HttpContent>? responseContent = null)
        : HttpMessageHandler
    {
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            var body = await request.Content!.ReadAsStringAsync(ct);
            var xml = await reply(body, ct);
            return new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = responseContent?.Invoke(xml) ?? new StringContent(xml, Encoding.UTF8, "text/xml")
            };
        }
    }

    [Fact]
    public async Task SeparateInstancesSerializeAndWaitingCancellationDoesNotSend()
    {
        var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var active = 0;
        var max = 0;
        var sent = 0;
        var handler = new Handler(async (_, ct) =>
        {
            Interlocked.Increment(ref sent);
            var current = Interlocked.Increment(ref active);
            max = Math.Max(max, current);
            entered.TrySetResult();
            await release.Task.WaitAsync(ct);
            Interlocked.Decrement(ref active);
            return Company;
        });
        var one = new XmlTallyDataSource(new HttpClient(handler));
        var two = new XmlTallyDataSource(new HttpClient(handler));
        var first = one.GetCompanyAsync(Url);
        await entered.Task;
        using var cancel = new CancellationTokenSource();
        var waiting = two.GetCompanyAsync(Url, cancel.Token);
        cancel.Cancel();
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => waiting);
        var second = two.GetCompanyAsync(Url);
        release.SetResult();
        await Task.WhenAll(first, second);
        Assert.Equal(1, max);
        Assert.Equal(2, sent);
    }

    [Fact]
    public async Task TimeoutOpensCircuitUntilExplicitIdentityCheckedHealthProbe()
    {
        var sends = 0;
        var fail = true;
        var handler = new Handler(async (_, ct) =>
        {
            Interlocked.Increment(ref sends);
            if (fail) await Task.Delay(Timeout.InfiniteTimeSpan, ct);
            return Company;
        });
        var one = new XmlTallyDataSource(new HttpClient(handler), TimeSpan.FromMilliseconds(30));
        var two = new XmlTallyDataSource(new HttpClient(handler));
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => one.GetCompanyAsync(Url));
        await Assert.ThrowsAsync<InvalidOperationException>(() => two.GetCompanyAsync(Url));
        Assert.Equal(1, sends);
        fail = false;
        await Assert.ThrowsAsync<InvalidOperationException>(() => two.DiscoverCompaniesAsync(Url, default));
        Assert.Equal(1, sends);
        await Assert.ThrowsAsync<CompanyMismatchException>(() => two.ReestablishHealthAsync(Url, "Other", "company-guid"));
        await Assert.ThrowsAsync<InvalidOperationException>(() => two.GetCompanyAsync(Url));
        await two.ReestablishHealthAsync(Url, "Acme", "company-guid");
        Assert.Equal("Acme", (await one.GetCompanyAsync(Url))!.Name);
    }

    [Fact]
    public async Task EnrolledRecoveryKeepsHoldForAmbiguousCompanyOrChangedRuntime()
    {
        var company = Guid.NewGuid();
        var companyRow = $"<COMPANY><NAME>Acme</NAME><GUID>{company:D}</GUID></COMPANY>";
        var reply = "<invalid";
        var sends = 0;
        var handler = new Handler((_, _) =>
        {
            sends++;
            return Task.FromResult(reply);
        });
        var source = new XmlTallyDataSource(new HttpClient(handler));
        await Assert.ThrowsAsync<InvalidOperationException>(() => source.GetCompanyAsync(Url));
        Assert.True(XmlTallyDataSource.IsProviderHeld(Url));

        reply = $"<RESPONSE>{companyRow}{companyRow}</RESPONSE>";
        await Assert.ThrowsAsync<AmbiguousTallyCompanyException>(() =>
            source.RecoverEnrolledCompanyAsync(Url, "Acme", company, default));
        Assert.True(XmlTallyDataSource.IsProviderHeld(Url));

        reply = $"<RESPONSE>{companyRow}</RESPONSE>";
        await Assert.ThrowsAsync<InvalidOperationException>(() =>
            source.RecoverEnrolledCompanyAsync(Url, "Acme", company, default,
                () => throw new InvalidOperationException("Wrong company directory")));
        Assert.Equal(2, sends);
        Assert.True(XmlTallyDataSource.IsProviderHeld(Url));

        var checks = 0;
        await Assert.ThrowsAsync<InvalidOperationException>(() =>
            source.RecoverEnrolledCompanyAsync(Url, "Acme", company, default, () =>
            {
                if (++checks == 2) throw new InvalidOperationException("Provider restarted");
            }));
        Assert.Equal(3, sends);
        Assert.True(XmlTallyDataSource.IsProviderHeld(Url));

        await source.RecoverEnrolledCompanyAsync(Url, "Acme", company, default);
        Assert.Equal(4, sends);
        Assert.False(XmlTallyDataSource.IsProviderHeld(Url));
    }

    [Fact]
    public async Task InFlightCancellationLeavesDurableHoldAndLoopbackAliasesShareTheLease()
    {
        var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var sends = 0;
        var handler = new Handler(async (_, ct) =>
        {
            if (Interlocked.Increment(ref sends) == 1)
            {
                entered.SetResult();
                await Task.Delay(Timeout.InfiniteTimeSpan, ct);
            }
            return Company;
        });
        const string origin = "http://127.0.0.1:9000";
        const string alias = "http://localhost:9000";
        var source = new XmlTallyDataSource(new HttpClient(handler));
        using var stop = new CancellationTokenSource();
        var active = source.GetCompanyAsync(origin, stop.Token);
        await entered.Task;
        Assert.True(XmlTallyDataSource.IsProviderHeld(alias));
        stop.Cancel();
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => active);

        var reopened = new XmlTallyDataSource(new HttpClient(handler));
        var state = Directory.GetFiles(XmlTallyDataSource.ProviderStateDirectory!).Single();
        Assert.True(XmlTallyDataSource.IsReadOnlyProviderHeld(alias));
        using (File.Open(state, FileMode.Open, FileAccess.ReadWrite, FileShare.None))
            await Assert.ThrowsAsync<InvalidOperationException>(() => reopened.ReestablishHealthAsync(alias, "Acme", "company-guid"));
        await Assert.ThrowsAsync<InvalidOperationException>(() => reopened.GetCompanyAsync(alias));
        Assert.Equal(1, sends);
        await reopened.ReestablishHealthAsync(alias, "Acme", "company-guid");
        Assert.False(XmlTallyDataSource.IsProviderHeld(origin));
    }

    [Fact]
    public async Task AutomaticRecoveryUsesOnlyAgedReadHoldsAndVerifiesTheEnrolledCompany()
    {
        var company = Guid.NewGuid();
        var duplicate = true;
        var sends = 0;
        var handler = new Handler((_, _) =>
        {
            if (++sends == 1) return Task.FromResult("<invalid");
            var other = duplicate ? company : Guid.NewGuid();
            return Task.FromResult($"""
                <RESPONSE><COMPANY><NAME>Acme</NAME><GUID>{company:D}</GUID></COMPANY>
                <COMPANY><NAME>Other</NAME><GUID>{other:D}</GUID></COMPANY></RESPONSE>
                """);
        });
        var source = new XmlTallyDataSource(new HttpClient(handler));
        await Assert.ThrowsAsync<InvalidOperationException>(() => source.GetCompanyAsync(Url));
        Assert.True(XmlTallyDataSource.IsReadOnlyProviderHeld(Url));
        var reopened = new XmlTallyDataSource(new HttpClient(handler));
        Task Recover() => reopened.RecoverEnrolledCompanyAsync(Url, "Acme", company, default, automatic: true);
        await Assert.ThrowsAsync<InvalidOperationException>(Recover);
        Assert.Equal(1, sends);

        var marker = Directory.GetFiles(XmlTallyDataSource.ProviderStateDirectory!).Single();
        void AgeMarker() => File.SetLastWriteTimeUtc(marker, DateTime.UtcNow - TimeSpan.FromMinutes(2));
        AgeMarker();
        await Assert.ThrowsAsync<AmbiguousTallyCompanyException>(Recover);
        Assert.True(XmlTallyDataSource.IsReadOnlyProviderHeld(Url));
        duplicate = false;
        AgeMarker();
        await Recover();
        Assert.False(XmlTallyDataSource.IsProviderHeld(Url));
        Assert.Equal(3, sends);

        File.WriteAllBytes(marker, [0]); // Earlier builds used this marker for both reads and imports.
        AgeMarker();
        Assert.True(XmlTallyDataSource.IsProviderHeld(Url));
        Assert.False(XmlTallyDataSource.IsReadOnlyProviderHeld(Url));
        await Assert.ThrowsAsync<InvalidOperationException>(Recover);
        Assert.Equal(3, sends);
    }

    [Fact]
    public async Task WholeVoucherBatchesGrowOnSmallResponsesAndShrinkAfterLargeResponses()
    {
        var headers = Enumerable.Range(1, 17).ToDictionary(i => i,
            i => $"<VOUCHER><GUID>native-{i}</GUID><MASTERID>{i}</MASTERID><ALTERID>1</ALTERID></VOUCHER>");
        var sizes = new List<int>();
        var handler = new Handler((body, _) =>
        {
            if (body.Contains("<TYPE>Company</TYPE>")) return Task.FromResult(Company);
            var m = System.Text.RegularExpressions.Regex.Matches(body, @"\$MasterID = (\d+)");
            if (m.Count == 0) return Task.FromResult("<RESPONSE>" + string.Concat(headers.Values) + "</RESPONSE>");
            sizes.Add(m.Count);
            var padding = sizes.Count == 2 ? "<NOTE>" + new string('x', 2 * 1024 * 1024) + "</NOTE>" : "";
            var rows = m.Select(id => headers[int.Parse(id.Groups[1].Value)]);
            return Task.FromResult("<RESPONSE>" + string.Concat(rows) + padding + "</RESPONSE>");
        });
        var source = new XmlTallyDataSource(new HttpClient(handler));
        var rows = await source.GetCompleteVouchersVerifiedAsync(Url, null, null, "Acme", "company-guid");
        Assert.Equal(new[] { 4, 8, 4, 1 }, sizes);
        Assert.Equal(headers.Count, rows.Select(row => row.ExternalId).Distinct().Count());
    }

    [Fact]
    public async Task RespectsDeclaredUtf16WithoutAByteOrderMark()
    {
        var xml = Company.Replace("Acme", "Acme ₹", StringComparison.Ordinal);
        var handler = new Handler((_, _) => Task.FromResult(xml),
            response => new StringContent(response, Encoding.Unicode, "text/xml"));
        var source = new XmlTallyDataSource(new HttpClient(handler));
        Assert.Equal("Acme ₹", (await source.GetCompanyAsync(Url))!.Name);
    }

    [Fact]
    public async Task OversizedAndMalformedResponsesTripCircuit()
    {
        var response = new string('x', 8 * 1024 * 1024 + 1);
        var source = new XmlTallyDataSource(new HttpClient(new Handler((_, _) => Task.FromResult(response))));
        await Assert.ThrowsAsync<InvalidDataException>(() => source.GetCompanyAsync(Url));
        await Assert.ThrowsAsync<InvalidOperationException>(() => source.GetCompanyAsync(Url));

        XmlTallyDataSource.ResetTestEndpoints();
        source = new XmlTallyDataSource(new HttpClient(new Handler((_, _) => Task.FromResult("<broken"))));
        await Assert.ThrowsAsync<InvalidOperationException>(() => source.GetCompanyAsync(Url));
        await Assert.ThrowsAsync<InvalidOperationException>(() => source.GetCompanyAsync(Url));
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task LedgerOutstandingsOnlyReleasesTheProviderAfterACompleteResponse(bool truncated)
    {
        var company = Guid.NewGuid();
        var day = new DateOnly(2026, 12, 12);
        var guid = $"{company:D}-00000001";
        const string malformed = "<ENVELOPE><BILLFIXED>Unexpected & data";
        var identity = Company.Replace("company-guid", company.ToString("D"));
        var handler = new Handler((body, _) => Task.FromResult(
            body.Contains("<ID>Ledger Outstandings</ID>") ? malformed : body.Contains("<ID>StockFlowOutstandingLedgerKeys</ID>")
                ? $"<RESPONSE><LEDGER NAME=\"Buyer\"><GUID>{guid}</GUID><MASTERID>1</MASTERID><ALTERID>3</ALTERID></LEDGER></RESPONSE>"
                : identity), xml =>
        {
            var content = new StringContent(xml, Encoding.UTF8, "text/xml");
            if (xml == malformed && truncated) content.Headers.ContentLength = Encoding.UTF8.GetByteCount(xml) + 1;
            return content;
        });
        var source = new XmlTallyDataSource(new HttpClient(handler));
        Task Read() => source.ReadLedgerOutstandingsAsync(Url, "Acme", company, "Buyer", guid, day, day, default);
        if (truncated)
        {
            await Assert.ThrowsAsync<IOException>(Read);
            Assert.True(XmlTallyDataSource.IsProviderHeld(Url));
        }
        else
        {
            await Assert.ThrowsAsync<UnsupportedLedgerOutstandingReportException>(Read);
            Assert.False(XmlTallyDataSource.IsProviderHeld(Url));
            Assert.Equal("Acme", (await source.GetCompanyAsync(Url))!.Name);
        }
    }

    [Fact]
    public async Task VoucherHeadersRejectAWellFormedBodyShorterThanDeclared()
    {
        const string response = "<ENVELOPE><HEADER><STATUS>1</STATUS></HEADER><BODY><DATA><COLLECTION/></DATA></BODY></ENVELOPE>";
        var handler = new Handler((_, _) => Task.FromResult(response), xml =>
        {
            var content = new StringContent(xml, Encoding.UTF8, "text/xml");
            content.Headers.ContentLength = Encoding.UTF8.GetByteCount(xml) + 1;
            return content;
        });
        var source = new XmlTallyDataSource(new HttpClient(handler));
        var day = new DateTime(2026, 12, 12);
        await Assert.ThrowsAsync<IOException>(() => source.ReadTypedVoucherCensusAsync(
            Url, "Acme", Guid.NewGuid(), day, day, ["Sales"], default));
        Assert.True(XmlTallyDataSource.IsProviderHeld(Url));
    }

    [Fact]
    public async Task LedgerOutstandingsSkipsAnUnsupportedIdentityReplyWithoutHoldingTheCompany()
    {
        var company = Guid.NewGuid();
        var guid = $"{company:D}-00000001";
        var companyReply = Company.Replace("company-guid", company.ToString("D"));
        var requests = new List<string>();
        var handler = new Handler((body, _) =>
        {
            requests.Add(body);
            return Task.FromResult(body.Contains("<ID>StockFlowOutstandingLedgerKeys</ID>")
                ? "<ERROR>Unsupported ledger response</ERROR>" : companyReply);
        });
        var source = new XmlTallyDataSource(new HttpClient(handler));
        var day = new DateOnly(2026, 12, 13);
        await Assert.ThrowsAsync<UnsupportedLedgerOutstandingReportException>(() =>
            source.ReadLedgerOutstandingsAsync(Url, "Acme", company, "Buyer", guid, day, day, default));
        Assert.DoesNotContain(requests, body => body.Contains("<ID>Ledger Outstandings</ID>"));
        Assert.False(XmlTallyDataSource.IsProviderHeld(Url));
        Assert.Equal("Acme", (await source.GetCompanyAsync(Url))!.Name);
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public async Task EnforcesBothDeclaredAndStreamedByteLimits(bool declaredOversize)
    {
        const int limit = 8 * 1024 * 1024;
        var handler = new Handler((_, _) => Task.FromResult(string.Empty), _ =>
        {
            var content = new StreamContent(new MemoryStream(new byte[declaredOversize ? 1 : limit + 1]));
            content.Headers.ContentLength = declaredOversize ? limit + 1 : 1;
            return content;
        });
        var source = new XmlTallyDataSource(new HttpClient(handler));
        await Assert.ThrowsAsync<InvalidDataException>(() => source.GetCompanyAsync(Url));
        await Assert.ThrowsAsync<InvalidOperationException>(() => source.GetCompanyAsync(Url));
    }

    [Fact]
    public async Task MetadataIsLightButCompleteSyncRequiresExactlyMatchingDetail()
    {
        var requests = new List<string>();
        var handler = new Handler((body, _) =>
        {
            requests.Add(body);
            if (body.Contains("<TYPE>Company</TYPE>")) return Task.FromResult(Company);
            if (body.Contains("StockFlowExactMaster"))
                return Task.FromResult("""
                    <RESPONSE><VOUCHER>
                      <GUID>v1</GUID><ALTERID>7</ALTERID><MASTERID>12</MASTERID>
                      <ALLLEDGERENTRIES.LIST>
                        <LEDGERNAME>Cash</LEDGERNAME><AMOUNT>10</AMOUNT>
                        <BILLALLOCATIONS.LIST><NAME>Example</NAME><AMOUNT>10</AMOUNT></BILLALLOCATIONS.LIST>
                        <BILLALLOCATIONS.LIST/>
                      </ALLLEDGERENTRIES.LIST>
                      <ALLLEDGERENTRIES.LIST/>
                      <LEDGERENTRIES.LIST><LEDGERNAME>Cash</LEDGERNAME><AMOUNT>10</AMOUNT></LEDGERENTRIES.LIST>
                    </VOUCHER><VOUCHER/></RESPONSE>
                    """);
            return Task.FromResult("""
                <RESPONSE><CMPINFO><VOUCHER>1</VOUCHER></CMPINFO>
                  <VOUCHER><GUID>v1</GUID><ALTERID>7</ALTERID><MASTERID>12</MASTERID></VOUCHER>
                  <VOUCHER/>
                </RESPONSE>
                """);
        });
        var source = new XmlTallyDataSource(new HttpClient(handler));
        var metadata = await source.GetVoucherMetadataVerifiedAsync(Url, new DateTime(2026, 11, 1), new DateTime(2026, 11, 2), "Acme", "company-guid");
        Assert.Empty(Assert.Single(metadata).LedgerEntries);
        Assert.DoesNotContain("AllLedgerEntries", requests[1]);
        Assert.Contains("<SVCURRENTCOMPANY>Acme</SVCURRENTCOMPANY>", requests[1]);
        Assert.Contains("<SVFROMDATE>20261101</SVFROMDATE>", requests[1]);
        var complete = await source.GetCompleteVouchersVerifiedAsync(Url, null, null, "Acme", "company-guid");
        var entry = Assert.Single(Assert.Single(complete).LedgerEntries);
        Assert.Equal(10, entry.Amount);
        Assert.Equal("Example", Assert.Single(entry.BillAllocations).BillName);
        Assert.Contains("$MasterID = 12", requests[^1]);
        Assert.Contains("AllLedgerEntries", requests[^1]);
    }

    [Fact]
    public async Task MissingOrMismatchedVoucherIdentityNeverReturnsPartialAccountingData()
    {
        var response = "<RESPONSE><VOUCHER><GUID>v1</GUID></VOUCHER></RESPONSE>";
        var source = new XmlTallyDataSource(new HttpClient(new Handler((body, _) =>
            Task.FromResult(body.Contains("<TYPE>Company</TYPE>") ? Company : response))));
        await Assert.ThrowsAsync<InvalidOperationException>(() =>
            source.GetCompleteVouchersVerifiedAsync(Url, null, null, "Acme", "company-guid"));

        response = "<RESPONSE><VOUCHER><GUID>v1</GUID><MASTERID>12</MASTERID></VOUCHER></RESPONSE>";
        var handler = new Handler((body, _) => Task.FromResult(body.Contains("<TYPE>Company</TYPE>") ? Company
            : body.Contains("StockFlowExactMaster")
                ? "<RESPONSE><VOUCHER><GUID>v2</GUID><MASTERID>13</MASTERID></VOUCHER></RESPONSE>" : response));
        source = new XmlTallyDataSource(new HttpClient(handler));
        await Assert.ThrowsAsync<InvalidOperationException>(() =>
            source.GetCompleteVouchersVerifiedAsync(Url, null, null, "Acme", "company-guid"));
    }
}
