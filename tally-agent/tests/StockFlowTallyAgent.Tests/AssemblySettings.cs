using System.Runtime.CompilerServices;
using StockFlowTallyAgent.Infrastructure.Http;
using Xunit;

[assembly: CollectionBehavior(DisableTestParallelization = true)]

internal static class AssemblySettings
{
    [ModuleInitializer]
    internal static void UseIsolatedProviderState() => XmlTallyDataSource.ResetTestEndpoints();
}
