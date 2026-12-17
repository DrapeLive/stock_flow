using System.Net;
using System.Text;
using StockFlowTallyAgent.Infrastructure.Http;

namespace StockFlowTallyAgent.Tests;

public class ConnectorBackendOriginTests
{
    [Theory]
    [InlineData("https://StockFlow.example/", "https://stockflow.example")]
    [InlineData("https://stockflow.example:443", "https://stockflow.example")]
    [InlineData("https://127.0.0.1:19445", "https://127.0.0.1:19445")]
    [InlineData("http://127.0.0.1:19445", null)]
    [InlineData("https://example.invalid/?", null)]
    [InlineData("https://example.invalid/#", null)]
    [InlineData("https://pass@example.invalid/", null)]
    [InlineData("https://example.invalid/a/..", null)]
    [InlineData("https://example.invalid\\", null)]
    [InlineData("example.invalid", null)]
    public void AcceptsOnlyAnHttpsOrigin(string url, string? expected) =>
        Assert.Equal(expected, ConnectorBackendOrigin.HttpsOrigin(url));

    [Theory]
    [InlineData(HttpStatusCode.Redirect, "application/json", true)]
    [InlineData(HttpStatusCode.OK, "text/html", true)]
    [InlineData(HttpStatusCode.OK, "application/json", false)]
    public async Task RejectsRedirectsAndIncompatibleEndpoints(HttpStatusCode status, string contentType, bool acceptsPost)
    {
        using var client = new HttpClient(new MetadataTransport(status, contentType, acceptsPost));
        await Assert.ThrowsAsync<InvalidOperationException>(() => ConnectorBackendOrigin.VerifyAsync(client, "https://fixture.invalid"));
    }

    [Fact]
    public async Task ChecksBothEndpointsWithoutCredentials()
    {
        var server = new MetadataTransport(HttpStatusCode.OK, "application/json", true);
        using var client = new HttpClient(server);
        await ConnectorBackendOrigin.VerifyAsync(client, "https://fixture.invalid");
        Assert.Equal(new[] { "/api/auth/login/", "/api/tally/connector/device-pairing/" }, server.Paths);
    }

    private sealed class MetadataTransport(HttpStatusCode status, string contentType, bool acceptsPost) : HttpMessageHandler
    {
        public List<string> Paths { get; } = [];

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            Assert.Equal(HttpMethod.Options, request.Method);
            Assert.Null(request.Headers.Authorization);
            Assert.Null(request.Content);
            Assert.False(request.Headers.Contains("Cookie"));
            Assert.False(request.Headers.Contains("X-Api-Key"));
            Assert.False(request.Headers.Contains("X-Tally-Installation-Key"));
            Paths.Add(request.RequestUri!.AbsolutePath);
            var response = new HttpResponseMessage(status)
            {
                Content = new StringContent("{\"name\":\"Connector endpoint\"}", Encoding.UTF8, contentType)
            };
            if (acceptsPost) response.Content.Headers.Allow.Add("POST");
            return Task.FromResult(response);
        }
    }
}
