using StockFlowTallyAgent.Core.Interfaces;

namespace StockFlowTallyAgent.Infrastructure.Logging;

public class FileLogger : IFileLogger
{
    /// <summary>Rotate the active log once it grows past this size so
    /// diagnostics stay bounded (the previous file becomes *.old).</summary>
    public const long MaxLogBytes = 5 * 1024 * 1024;

    private readonly object _gate = new();

    public FileLogger(string logFilePath)
    {
        LogFilePath = logFilePath;
        Directory.CreateDirectory(Path.GetDirectoryName(logFilePath)!);
    }

    public string LogFilePath { get; }

    public void Info(string message) => Write("INFO", message);

    public void Error(string message, Exception? ex = null)
        => Write("ERROR", ex is null ? message : $"{message} ({ex.GetType().Name})");

    private void Write(string level, string message)
    {
        lock (_gate)
        {
            try
            {
                var info = new FileInfo(LogFilePath);
                if (info.Exists && info.Length > MaxLogBytes)
                {
                    var rotated = LogFilePath + ".old";
                    File.Delete(rotated);
                    File.Move(LogFilePath, rotated);
                }
            }
            catch (IOException)
            {
                // Rotation is best-effort; never lose the log line itself.
            }
            File.AppendAllText(LogFilePath, $"{DateTime.Now:O} [{level}] {message}{Environment.NewLine}");
        }
    }
}
