using System.Net.Http.Headers;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace StockFlowTallyAgent.Infrastructure.Http;

public static class ConnectorBackendOrigin
{
    public static string ProfileDirectory(string root, string? origin, string? installedOrigin)
    {
        if (origin is null) return root;
        if (HttpsOrigin(origin) != origin)
            throw new ArgumentException("Use a canonical HTTPS origin for the connector profile.", nameof(origin));
        var key = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(origin)));
        var configured = origin == installedOrigin ? root : Path.Combine(root, "backends", key);
        var isolated = Path.Combine(root, "profiles", key);
        // An installed acceptance profile already has its own credentials and journal for this origin.
        return !File.Exists(Path.Combine(configured, "agent.db")) && File.Exists(Path.Combine(isolated, "agent.db"))
            ? isolated : configured;
    }

    public static string? HttpsOrigin(string? input)
    {
        if (input is null || input.IndexOfAny(['\\', '?', '#', '@']) >= 0
            || !Uri.TryCreate(input.Trim(), UriKind.Absolute, out var uri)
            || uri is not { Scheme: "https", UserInfo: "", AbsolutePath: "/", Query: "", Fragment: "" }
            || uri.HostNameType == UriHostNameType.Unknown
            || !input.TrimStart().StartsWith("https://", StringComparison.OrdinalIgnoreCase))
            return null;
        var authority = input.Trim().AsSpan("https://".Length).TrimEnd('/');
        return authority.Contains('/') || authority.Contains(' ') ? null : uri.GetLeftPart(UriPartial.Authority);
    }

    public static async Task VerifyAsync(HttpClient client, string origin, CancellationToken ct = default)
    {
        foreach (var path in new[] { "/api/auth/login/", "/api/tally/connector/device-pairing/" })
        {
            using var request = new HttpRequestMessage(HttpMethod.Options, origin + path);
            request.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("application/json"));
            using var response = await client.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, ct);
            if (!response.IsSuccessStatusCode || response.Content.Headers.ContentType?.MediaType != "application/json"
                || !response.Content.Headers.Allow.Contains("POST") || response.Content.Headers.ContentLength > 16_384)
                throw new InvalidOperationException("This server does not expose compatible StockFlow sign-in and connector enrollment.");
            await using var body = await response.Content.ReadAsStreamAsync(ct);
            var bytes = new byte[16_385];
            var length = await body.ReadAtLeastAsync(bytes, bytes.Length, throwOnEndOfStream: false, ct);
            if (length == bytes.Length)
                throw new InvalidOperationException("The server returned unexpected connector information.");
            using var metadata = JsonDocument.Parse(bytes.AsMemory(0, length));
            if (metadata.RootElement.ValueKind != JsonValueKind.Object
                || !metadata.RootElement.TryGetProperty("name", out var name) || name.ValueKind != JsonValueKind.String
                || string.IsNullOrWhiteSpace(name.GetString()))
                throw new InvalidOperationException("The server returned unexpected connector information.");
        }
    }
}
