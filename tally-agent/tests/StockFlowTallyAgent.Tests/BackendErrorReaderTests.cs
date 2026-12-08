using System.Net;
using System.Net.Http.Headers;
using System.Text;
using StockFlowTallyAgent.Infrastructure.Http;

namespace StockFlowTallyAgent.Tests;

public class BackendErrorReaderTests
{
    private static HttpResponseMessage Response(HttpStatusCode status, string body, string mediaType)
    {
        return new HttpResponseMessage(status)
        {
            ReasonPhrase = "Test Reason",
            Content = new StringContent(body, Encoding.UTF8, mediaType),
        };
    }

    [Fact]
    public async Task HtmlBodyIsNeverSurfaced()
    {
        var html =
            "<!DOCTYPE html><html><head><title>Server Error (500)</title></head><body>"
            + new string('x', 50_000)
            + "</body></html>";

        var error = await BackendErrorReader.ReadAsync(
            Response(HttpStatusCode.InternalServerError, html, "text/html"),
            "synchronization finalization");

        Assert.Equal(500, error.StatusCode);
        Assert.True(error.IsHtml);
        Assert.DoesNotContain("<", error.Message);
        Assert.DoesNotContain("<html", error.Message, StringComparison.OrdinalIgnoreCase);
        Assert.Contains("HTTP 500", error.Message);
        Assert.Contains("synchronization finalization", error.Message);
        Assert.Contains("Check server logs", error.Message);
        Assert.True(error.Message.Length <= BackendErrorReader.MaxMessageChars);
    }

    [Fact]
    public async Task JsonValidationDetailIsPreserved()
    {
        var error = await BackendErrorReader.ReadAsync(
            Response(HttpStatusCode.Conflict,
                "{\"detail\":\"A newer Tally snapshot is already stored. Sync a newer Tally snapshot.\"}",
                "application/json"),
            "synchronization finalization");

        Assert.False(error.IsHtml);
        Assert.Equal(
            "A newer Tally snapshot is already stored. Sync a newer Tally snapshot.",
            error.Message);
        Assert.Equal(error.Message, error.Detail);
    }

    [Fact]
    public async Task JsonFieldErrorsAreFlattenedIntoActionableMessage()
    {
        var error = await BackendErrorReader.ReadAsync(
            Response(HttpStatusCode.BadRequest,
                "{\"batch_index\":[\"A valid integer is required.\"],\"ledgers\":[\"This field is required.\"]}",
                "application/json"),
            "ledger upload");

        // JSON validation errors are preserved verbatim so they stay actionable.
        Assert.Contains("batch_index", error.Message);
        Assert.Contains("A valid integer is required.", error.Message);
        Assert.Contains("ledgers", error.Message);
        Assert.True(error.Message.Length <= BackendErrorReader.MaxMessageChars);
    }

    [Fact]
    public async Task JsonServerErrorResponseUsesBackendDetail()
    {
        // Shape returned by the backend's JSON exception handler.
        var error = await BackendErrorReader.ReadAsync(
            Response(HttpStatusCode.InternalServerError,
                "{\"detail\":\"A server error occurred. Check the server logs for details.\"}",
                "application/json"),
            "synchronization finalization");

        Assert.Equal("A server error occurred. Check the server logs for details.", error.Message);
        Assert.DoesNotContain("<", error.Message);
    }

    [Fact]
    public async Task PlainTextBodyIsFlattenedAndCapped()
    {
        var text = string.Join(" ", Enumerable.Repeat("validation failed at field", 500));

        var error = await BackendErrorReader.ReadAsync(
            Response(HttpStatusCode.BadRequest, text, "text/plain"),
            "ledger upload");

        Assert.StartsWith("HTTP 400:", error.Message);
        Assert.DoesNotContain("\n", error.Message);
        Assert.True(error.Message.Length <= BackendErrorReader.MaxMessageChars);
    }

    [Fact]
    public async Task EmptyBodyFallsBackToStatusMessage()
    {
        var error = await BackendErrorReader.ReadAsync(
            Response(HttpStatusCode.InternalServerError, string.Empty, "text/html"),
            "group upload");

        Assert.Equal(500, error.StatusCode);
        Assert.Contains("HTTP 500", error.Message);
        Assert.Contains("group upload", error.Message);
        Assert.True(error.Message.Length <= BackendErrorReader.MaxMessageChars);
    }

    [Fact]
    public async Task OversizedBodyIsNotFullyRead()
    {
        var payload = Encoding.UTF8.GetBytes(new string('a', 5 * 1024 * 1024));
        var stream = new PeekStream(payload);
        var response = new HttpResponseMessage(HttpStatusCode.InternalServerError)
        {
            Content = new StreamContent(stream),
        };
        response.Content.Headers.ContentType = new MediaTypeHeaderValue("text/html");

        var error = await BackendErrorReader.ReadAsync(response, "ledger upload");

        Assert.True(
            stream.PositionAtDispose < 1024 * 1024,
            $"reader consumed {stream.PositionAtDispose} of {payload.Length} bytes; expected a bounded read");
        Assert.DoesNotContain("<", error.Message);
        Assert.True(error.Message.Length <= BackendErrorReader.MaxMessageChars);
    }

    [Fact]
    public async Task SecretsAreRedactedFromMessages()
    {
        var error = await BackendErrorReader.ReadAsync(
            Response(HttpStatusCode.Unauthorized,
                "{\"detail\":\"Key sfk_supersecretvalue1 rejected for Bearer abcdef.ghijkl.mnop\"}",
                "application/json"),
            "connector context");

        Assert.DoesNotContain("sfk_supersecretvalue1", error.Message);
        Assert.Contains("sfk_***", error.Message);
        Assert.DoesNotContain("abcdef.ghijkl.mnop", error.Message);
        Assert.Contains("Bearer ***", error.Message);
    }

    [Fact]
    public void RedactMasksApiKeyHeaderStyleValues()
    {
        var redacted = BackendErrorReader.Redact("request header X-Api-Key: sfk_anothersecret123 failed");
        Assert.DoesNotContain("sfk_anothersecret123", redacted);
        Assert.Contains("***", redacted);
    }

    private sealed class PeekStream : MemoryStream
    {
        public PeekStream(byte[] data) : base(data) { }
        public long PositionAtDispose { get; private set; }

        protected override void Dispose(bool disposing)
        {
            PositionAtDispose = Position;
            base.Dispose(disposing);
        }
    }
}
