using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace StockFlowTallyAgent.Infrastructure.Http;

/// <summary>A user-safe summary of a failed backend HTTP response.</summary>
public sealed class BackendHttpError
{
    public int StatusCode { get; init; }
    public string ReasonPhrase { get; init; } = string.Empty;
    public string Operation { get; init; } = string.Empty;
    public string ContentType { get; init; } = string.Empty;
    public bool IsHtml { get; init; }
    /// <summary>JSON error detail when the backend returned JSON (actionable).</summary>
    public string Detail { get; init; } = string.Empty;
    /// <summary>Short, redacted, never-HTML message safe to show in history/UI.</summary>
    public string Message { get; init; } = string.Empty;
}

/// <summary>
/// Single place that turns a failed backend response into a short, safe message.
///
/// Rules:
/// - JSON error bodies (DRF validation errors, conflict details) are preserved.
/// - HTML bodies (Django error/debug pages) are never surfaced; a generic
///   "HTTP {status}: Backend {operation} failed." message is used instead.
/// - Bodies are read at most <see cref="MaxBodyChars"/> characters so huge
///   responses are not buffered, and messages are capped at
///   <see cref="MaxMessageChars"/> characters.
/// - API keys, bearer tokens and similar secrets are redacted.
/// </summary>
public static class BackendErrorReader
{
    /// <summary>Hard cap on how much of a response body is ever read.</summary>
    public const int MaxBodyChars = 64 * 1024;

    /// <summary>Cap for user-facing messages stored in activity history.</summary>
    public const int MaxMessageChars = 300;

    public static async Task<BackendHttpError> ReadAsync(
        HttpResponseMessage response,
        string operation,
        CancellationToken ct = default)
    {
        var status = (int)response.StatusCode;
        var reason = response.ReasonPhrase ?? string.Empty;
        var mediaType = response.Content?.Headers.ContentType?.MediaType ?? string.Empty;

        string body;
        try
        {
            body = await ReadCappedBodyAsync(response, ct);
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            throw;
        }
        catch
        {
            body = string.Empty;
        }

        var trimmed = body.TrimStart();
        var isHtml =
            mediaType.Contains("html", StringComparison.OrdinalIgnoreCase)
            || trimmed.StartsWith("<!doctype", StringComparison.OrdinalIgnoreCase)
            || trimmed.StartsWith("<html", StringComparison.OrdinalIgnoreCase);
        var looksJson =
            mediaType.Contains("json", StringComparison.OrdinalIgnoreCase)
            || trimmed.StartsWith('{')
            || trimmed.StartsWith('[');

        var detail = looksJson && body.Length > 0 ? TryExtractJsonMessage(body) : string.Empty;
        var message = ComposeMessage(status, operation, reason, isHtml, detail, body);

        return new BackendHttpError
        {
            StatusCode = status,
            ReasonPhrase = reason,
            Operation = operation,
            ContentType = mediaType,
            IsHtml = isHtml,
            Detail = detail,
            Message = Redact(message),
        };
    }

    /// <summary>Masks API keys, bearer tokens and similar secrets.</summary>
    public static string Redact(string? text)
    {
        if (string.IsNullOrEmpty(text)) return string.Empty;
        var result = Regex.Replace(text, @"\b(sfk_|sfat_)[A-Za-z0-9_\-=+/]{6,}", "$1***");
        result = Regex.Replace(result, @"\bBearer\s+[A-Za-z0-9._\-]+", "Bearer ***", RegexOptions.IgnoreCase);
        result = Regex.Replace(
            result,
            @"(x-api-key|api[_-]?key)\b([""']?\s*[:=]\s*[""']?)[^\s""',;]+",
            "$1$2***",
            RegexOptions.IgnoreCase);
        return result;
    }

    private static string ComposeMessage(
        int status,
        string operation,
        string reason,
        bool isHtml,
        string jsonDetail,
        string body)
    {
        // Authentication failures get connector-specific guidance first; any
        // JSON detail from the backend is appended because it may explain the
        // exact reason (disabled connection, revoked key, ...).
        if (status is 401 or 403)
        {
            var guidance = $"HTTP {status}: Authentication rejected. The API key is invalid, expired, or revoked. Update credentials in Settings.";
            return string.IsNullOrWhiteSpace(jsonDetail) ? guidance : $"{guidance} {jsonDetail}";
        }

        // Actionable JSON errors (validation messages, conflict details) win.
        if (!string.IsNullOrWhiteSpace(jsonDetail))
            return Cap(jsonDetail);

        var trimmed = body.TrimStart();
        var isPlain = body.Length > 0 && !isHtml;

        // Plain-text bodies from 4xx responses are usually short and actionable.
        if (isPlain && status < 500)
        {
            var flat = Regex.Replace(body.Trim(), @"\s+", " ");
            return Cap($"HTTP {status}: {flat}");
        }

        // HTML debug pages, empty bodies and 5xx bodies: never echo the body.
        return Cap(status switch
        {
            400 => $"HTTP {400}: The backend rejected the {operation} request.",
            404 => $"HTTP 404: Backend endpoint not found while sending {operation}. Check the backend URL in Settings.",
            409 => $"HTTP 409: The {operation} conflicts with existing data on the backend.",
            429 => $"HTTP 429: Rate limited while sending {operation}. Try again shortly.",
            >= 500 => $"HTTP {status}: Backend {operation} failed. Check server logs.",
            _ => WithReason($"HTTP {status}: The backend returned an unexpected response while sending {operation}.", reason),
        });
    }

    private static string WithReason(string message, string reason)
        => string.IsNullOrWhiteSpace(reason) ? message : $"{message} ({reason})";

    private static string Cap(string text)
    {
        text = text.Trim();
        if (text.Length <= MaxMessageChars) return text;
        return text[..(MaxMessageChars - 1)].TrimEnd() + "…";
    }

    private static async Task<string> ReadCappedBodyAsync(HttpResponseMessage response, CancellationToken ct)
    {
        if (response.Content is null) return string.Empty;
        await using var stream = await response.Content.ReadAsStreamAsync(ct);
        using var reader = new StreamReader(stream, Encoding.UTF8);
        var buffer = new char[2048];
        var builder = new StringBuilder();
        while (builder.Length < MaxBodyChars)
        {
            var toRead = Math.Min(buffer.Length, MaxBodyChars - builder.Length);
            var read = await reader.ReadAsync(buffer.AsMemory(0, toRead), ct);
            if (read <= 0) break;
            builder.Append(buffer, 0, read);
        }
        return builder.ToString();
    }

    private static string TryExtractJsonMessage(string body)
    {
        try
        {
            using var document = JsonDocument.Parse(body);
            var root = document.RootElement;
            if (root.ValueKind == JsonValueKind.Object)
            {
                foreach (var name in new[] { "detail", "error", "tally_company_identifier" })
                {
                    if (root.TryGetProperty(name, out var value))
                    {
                        var text = Stringify(value);
                        if (!string.IsNullOrWhiteSpace(text)) return text;
                    }
                }

                // DRF field validation errors: {"field": ["message"] or "message"}.
                var parts = new List<string>();
                foreach (var property in root.EnumerateObject())
                {
                    if (parts.Count >= 5) break;
                    var text = Stringify(property.Value);
                    if (!string.IsNullOrWhiteSpace(text)) parts.Add($"{property.Name}: {text}");
                }
                if (parts.Count > 0) return string.Join("; ", parts);
            }
            else if (root.ValueKind == JsonValueKind.String)
            {
                var text = root.GetString();
                if (!string.IsNullOrWhiteSpace(text)) return text!;
            }
        }
        catch (JsonException)
        {
            // Truncated or non-JSON payload: fall back to status-based messaging.
        }
        return string.Empty;
    }

    private static string Stringify(JsonElement element) => element.ValueKind switch
    {
        JsonValueKind.String => element.GetString() ?? string.Empty,
        JsonValueKind.Array => string.Join(", ", element.EnumerateArray().Select(v => v.ToString())),
        JsonValueKind.Object => element.GetRawText(),
        JsonValueKind.Null or JsonValueKind.Undefined => string.Empty,
        _ => element.ToString(),
    };
}
