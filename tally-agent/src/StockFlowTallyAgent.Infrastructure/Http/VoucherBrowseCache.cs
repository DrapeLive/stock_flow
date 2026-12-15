using System.IO.Compression;
using System.Text;
using System.Xml.Linq;
using StockFlowTallyAgent.Core.Models;

namespace StockFlowTallyAgent.Infrastructure.Http;

// Only the ledger browsing projection may reuse these observations. Financial checkpoints,
// official balances and deletions require their own independent evidence.
internal sealed class VoucherBrowseCache(TimeProvider clock)
{
    private const int MaxBytes = 32 * 1024 * 1024;
    private readonly Dictionary<long, (VoucherCensusRow Header, long At, byte[] Xml)> _rows = [];
    private int _bytes;

    internal byte[]? Find(VoucherCensusRow row)
    {
        lock (_rows)
        {
            if (!_rows.TryGetValue(row.MasterId, out var old)) return null;
            if (old.Header == row && clock.GetElapsedTime(old.At) < TimeSpan.FromHours(1)) return old.Xml;
            _rows.Remove(row.MasterId);
            _bytes -= old.Xml.Length;
            return null;
        }
    }

    internal void Remember(VoucherCensusRow row, Voucher detail)
    {
        using var buffer = new MemoryStream();
        using (var compressor = new GZipStream(buffer, CompressionLevel.Fastest, leaveOpen: true))
        using (var writer = new StreamWriter(compressor, Encoding.UTF8))
            writer.Write(detail.RawXml);
        var xml = buffer.ToArray();
        lock (_rows)
        {
            if (_rows.Remove(row.MasterId, out var old)) _bytes -= old.Xml.Length;
            if (xml.Length > MaxBytes - _bytes || _rows.Count >= 100_000) return;
            _rows[row.MasterId] = (row, clock.GetTimestamp(), xml);
            _bytes += xml.Length;
        }
    }

    internal static XElement Read(byte[] bytes)
    {
        using var input = new MemoryStream(bytes);
        using var stream = new GZipStream(input, CompressionMode.Decompress);
        return XElement.Load(stream);
    }
}
