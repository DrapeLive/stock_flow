using System.Net;
using System.Net.Sockets;

namespace StockFlowTallyAgent.Infrastructure.Http;

public static class BackendHttpTransport
{
    private static readonly TimeSpan ConnectionAttemptDelay = TimeSpan.FromMilliseconds(250);

    public static SocketsHttpHandler Create() => new()
    {
        AllowAutoRedirect = false,
        UseProxy = false,
        UseCookies = false,
        ConnectCallback = ConnectAsync,
    };

    private static async ValueTask<Stream> ConnectAsync(SocketsHttpConnectionContext context, CancellationToken ct)
    {
        var endpoint = context.DnsEndPoint;
        var addresses = await Dns.GetHostAddressesAsync(endpoint.Host, ct).ConfigureAwait(false);
        if (addresses.Length == 0)
            throw new SocketException((int)SocketError.HostNotFound);

        // Keep the resolver's preferred family and order. Give the other family
        // a chance before one unreachable route consumes the HTTP deadline.
        var (preferred, alternate) = SplitAddresses(addresses);
        if (alternate.Length == 0)
            return await ConnectFamilyAsync(preferred, endpoint.Port, ct).ConfigureAwait(false);

        return await ConnectWithFallbackAsync(
            token => ConnectFamilyAsync(preferred, endpoint.Port, token),
            token => ConnectFamilyAsync(alternate, endpoint.Port, token),
            ConnectionAttemptDelay, ct).ConfigureAwait(false);
    }

    internal static (IPAddress[] Preferred, IPAddress[] Alternate) SplitAddresses(IPAddress[] addresses)
    {
        var family = addresses[0].AddressFamily;
        return (addresses.Where(address => address.AddressFamily == family).ToArray(),
            addresses.Where(address => address.AddressFamily != family).ToArray());
    }

    private static async Task<Stream> ConnectFamilyAsync(IPAddress[] addresses, int port, CancellationToken ct)
    {
        var socket = new Socket(addresses[0].AddressFamily, SocketType.Stream, ProtocolType.Tcp) { NoDelay = true };
        try
        {
            await socket.ConnectAsync(addresses, port, ct).ConfigureAwait(false);
            return new NetworkStream(socket, ownsSocket: true);
        }
        catch
        {
            socket.Dispose();
            throw;
        }
    }

    internal static async Task<Stream> ConnectWithFallbackAsync(Func<CancellationToken, Task<Stream>> connectPreferred,
        Func<CancellationToken, Task<Stream>> connectAlternate, TimeSpan delay, CancellationToken ct)
    {
        using var attempts = CancellationTokenSource.CreateLinkedTokenSource(ct);
        var preferred = connectPreferred(attempts.Token);
        Task<Stream>? alternate = null;
        Task<Stream>? selected = null;
        try
        {
            await Task.WhenAny(preferred, Task.Delay(delay, attempts.Token)).ConfigureAwait(false);
            ct.ThrowIfCancellationRequested();
            if (preferred.IsCompletedSuccessfully)
            {
                selected = preferred;
                return await preferred.ConfigureAwait(false);
            }

            alternate = connectAlternate(attempts.Token);
            var first = await Task.WhenAny(preferred, alternate).ConfigureAwait(false);
            var other = first == preferred ? alternate : preferred;
            var successful = first.IsCompletedSuccessfully ? first : other;
            var stream = await successful.ConfigureAwait(false);
            ct.ThrowIfCancellationRequested();
            selected = successful;
            return stream;
        }
        finally
        {
            await attempts.CancelAsync().ConfigureAwait(false);
            if (preferred != selected)
                await DisposeUnusedAsync(preferred).ConfigureAwait(false);
            if (alternate is not null && alternate != selected)
                await DisposeUnusedAsync(alternate).ConfigureAwait(false);
        }
    }

    private static async Task DisposeUnusedAsync(Task<Stream> attempt)
    {
        try
        {
            (await attempt.ConfigureAwait(false)).Dispose();
        }
        catch (Exception error) when (error is SocketException or OperationCanceledException)
        {
            // The selected connection or its error determines the result.
        }
    }
}
