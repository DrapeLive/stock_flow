using System.Net;
using System.Net.Sockets;

namespace StockFlowTallyAgent.Infrastructure.Http;

public static class BackendHttpTransport
{
    private static readonly TimeSpan ConnectionAttemptDelay = TimeSpan.FromMilliseconds(250);

    public static SocketsHttpHandler Create() => new()
    {
        AutomaticDecompression = DecompressionMethods.GZip,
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

        // Keep resolver preference and stagger attempts both across and within families.
        var (preferred, alternate) = SplitAddresses(addresses);
        Task<Stream> ConnectFamily(IPAddress[] family, CancellationToken token) => ConnectAddressesAsync(family,
            (address, attempt) => ConnectAddressAsync(address, endpoint.Port, attempt), ConnectionAttemptDelay, token);
        if (alternate.Length == 0)
            return await ConnectFamily(preferred, ct).ConfigureAwait(false);

        return await ConnectWithFallbackAsync(
            token => ConnectFamily(preferred, token),
            token => ConnectFamily(alternate, token),
            ConnectionAttemptDelay, ct).ConfigureAwait(false);
    }

    internal static (IPAddress[] Preferred, IPAddress[] Alternate) SplitAddresses(IPAddress[] addresses)
    {
        var family = addresses[0].AddressFamily;
        return (addresses.Where(address => address.AddressFamily == family).ToArray(),
            addresses.Where(address => address.AddressFamily != family).ToArray());
    }

    internal static Task<Stream> ConnectAddressesAsync(ReadOnlyMemory<IPAddress> addresses,
        Func<IPAddress, CancellationToken, Task<Stream>> connect, TimeSpan delay, CancellationToken ct)
    {
        var first = addresses.Span[0];
        return addresses.Length == 1 ? connect(first, ct) : ConnectWithFallbackAsync(
            token => connect(first, token),
            token => ConnectAddressesAsync(addresses[1..], connect, delay, token), delay, ct);
    }

    private static async Task<Stream> ConnectAddressAsync(IPAddress address, int port, CancellationToken ct)
    {
        var socket = new Socket(address.AddressFamily, SocketType.Stream, ProtocolType.Tcp) { NoDelay = true };
        try
        {
            await socket.ConnectAsync(address, port, ct).ConfigureAwait(false);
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
