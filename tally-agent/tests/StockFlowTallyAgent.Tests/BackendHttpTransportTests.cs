using System.Net;
using System.Net.Sockets;
using StockFlowTallyAgent.Infrastructure.Http;

namespace StockFlowTallyAgent.Tests;

public class BackendHttpTransportTests
{
    [Fact]
    public void BackendTransportAcceptsCompressedFinancialResponses()
    {
        using var transport = BackendHttpTransport.Create();
        Assert.Equal(DecompressionMethods.GZip, transport.AutomaticDecompression);
        Assert.False(transport.AllowAutoRedirect);
    }

    [Fact]
    public void KeepsResolverPreferenceAndAllAddresses()
    {
        var v6 = IPAddress.Parse("2001:db8::1");
        var v4 = IPAddress.Parse("192.0.2.1");
        var anotherV6 = IPAddress.Parse("2001:db8::2");

        var (preferred, alternate) = BackendHttpTransport.SplitAddresses([v6, v4, anotherV6]);
        Assert.Equal([v6, anotherV6], preferred);
        Assert.Equal([v4], alternate);

        (preferred, alternate) = BackendHttpTransport.SplitAddresses([v4]);
        Assert.Equal([v4], preferred);
        Assert.Empty(alternate);
    }

    [Fact]
    public async Task LeavesHealthyPreferredConnectionAlone()
    {
        using var expected = new MemoryStream();
        using var actual = await BackendHttpTransport.ConnectWithFallbackAsync(
            _ => Task.FromResult<Stream>(expected),
            _ => throw new InvalidOperationException("Fallback must stay idle."),
            TimeSpan.FromMilliseconds(250), CancellationToken.None);
        Assert.Same(expected, actual);
    }

    [Fact]
    public async Task UsesAlternateConnectionAndCancelsStalledAttempt()
    {
        using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(5));
        using var expected = new MemoryStream();
        var preferredCancelled = false;
        using var actual = await BackendHttpTransport.ConnectWithFallbackAsync(
            async token =>
            {
                using var observation = token.Register(() => preferredCancelled = true);
                await Task.Delay(Timeout.InfiniteTimeSpan, token);
                throw new InvalidOperationException("The preferred connection should time out.");
            },
            _ => Task.FromResult<Stream>(expected),
            TimeSpan.Zero, deadline.Token);

        Assert.Same(expected, actual);
        Assert.True(preferredCancelled);
    }

    [Fact]
    public async Task TriesTheNextAddressWhenTheFirstAddressOfTheSameFamilyStalls()
    {
        var unreachable = IPAddress.Parse("192.0.2.1");
        var reachable = IPAddress.Parse("192.0.2.2");
        using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(5));
        using var expected = new MemoryStream();
        var stalledAttemptCancelled = false;
        using var actual = await BackendHttpTransport.ConnectAddressesAsync(
            new[] { unreachable, reachable }, async (address, token) =>
            {
                if (address.Equals(reachable)) return expected;
                Assert.Equal(unreachable, address);
                using var observation = token.Register(() => stalledAttemptCancelled = true);
                await Task.Delay(Timeout.InfiniteTimeSpan, token);
                throw new InvalidOperationException("The unreachable address should be cancelled.");
            }, TimeSpan.Zero, deadline.Token);
        Assert.Same(expected, actual);
        Assert.True(stalledAttemptCancelled);
    }

    [Fact]
    public async Task TriesAlternateImmediatelyAfterSocketFailure()
    {
        using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(5));
        using var expected = new MemoryStream();
        using var actual = await BackendHttpTransport.ConnectWithFallbackAsync(
            _ => Task.FromException<Stream>(new SocketException((int)SocketError.NetworkUnreachable)),
            _ => Task.FromResult<Stream>(expected),
            Timeout.InfiniteTimeSpan, deadline.Token);
        Assert.Same(expected, actual);
    }

    [Fact]
    public async Task DisposesTheUnselectedSuccessfulConnection()
    {
        var preferred = new TaskCompletionSource<Stream>(TaskCreationOptions.RunContinuationsAsynchronously);
        using var expected = new MemoryStream();
        using var unused = new MemoryStream();
        using var actual = await BackendHttpTransport.ConnectWithFallbackAsync(
            _ => preferred.Task,
            _ =>
            {
                preferred.SetResult(expected);
                return Task.FromResult<Stream>(unused);
            },
            TimeSpan.Zero, CancellationToken.None);

        Assert.Same(expected, actual);
        Assert.False(unused.CanRead);
    }

    [Fact]
    public async Task CancelsBothAttemptsWhenTheRequestEnds()
    {
        using var deadline = new CancellationTokenSource();
        var alternateStarted = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var ended = 0;
        var pending = BackendHttpTransport.ConnectWithFallbackAsync(WaitForCancellation, token =>
        {
            alternateStarted.SetResult();
            return WaitForCancellation(token);
        }, TimeSpan.Zero, deadline.Token);

        await alternateStarted.Task.WaitAsync(TimeSpan.FromSeconds(5));
        await deadline.CancelAsync();
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => pending);
        Assert.Equal(2, ended);

        async Task<Stream> WaitForCancellation(CancellationToken token)
        {
            try
            {
                await Task.Delay(Timeout.InfiniteTimeSpan, token);
                throw new InvalidOperationException("The request should be cancelled.");
            }
            finally
            {
                Interlocked.Increment(ref ended);
            }
        }
    }
}
