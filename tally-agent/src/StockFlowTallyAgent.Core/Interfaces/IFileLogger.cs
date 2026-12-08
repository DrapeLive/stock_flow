namespace StockFlowTallyAgent.Core.Interfaces;
public interface IFileLogger
{
    void Info(string message);
    void Error(string message, Exception? ex = null);
    string LogFilePath { get; }
}
