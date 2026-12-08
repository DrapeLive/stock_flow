using System.Net.Http;
using System.Text;
using System.Xml.Linq;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Http;

class Program
{
    const string Url = "http://localhost:9000";
    const string CompanyName = "Stock_flow";
    const string ExpectedGuid = "0d8bda67-9326-4c3a-8ce4-8c60862bbd4a";

    static async Task Main(string[] args)
    {
        using var httpClient = new HttpClient();
        var dataSource = new XmlTallyDataSource(httpClient);
        var ct = new CancellationTokenSource(TimeSpan.FromSeconds(30)).Token;

        Console.WriteLine("=== R1.2N EXTRACTION FIX AUDIT ===");
        Console.WriteLine($"Company: {CompanyName} (GUID: {ExpectedGuid})");
        Console.WriteLine();

        // Step 1: Company verification
        Console.WriteLine("--- COMPANY ---");
        CompanyInfo? company = null;
        try
        {
            company = await dataSource.GetCompanyAsync(Url, ct);
            Console.WriteLine($"Name: {company?.Name ?? "NULL"}");
            Console.WriteLine($"GUID: {company?.Guid ?? "NULL"}");
            Console.WriteLine($"GSTIN: {company?.Gstin ?? "NULL"}");
            Console.WriteLine($"Address: {company?.Address ?? "NULL"}");
        }
        catch (Exception ex)
        {
            Console.WriteLine($"ERROR: {ex.Message}");
        }
        Console.WriteLine();

        // Step 2: GST Registrations from TaxUnit collection
        Console.WriteLine("--- GST REGISTRATIONS (TaxUnit Collection) ---");
        IReadOnlyList<GstRegistration> gstRegs = new List<GstRegistration>();
        try
        {
            gstRegs = await dataSource.GetGstRegistrationsVerifiedAsync(Url, CompanyName, ExpectedGuid, ct);
            foreach (var reg in gstRegs)
            {
                Console.WriteLine($"ExternalId={reg.ExternalId}, Name={reg.Name}, Gstin={reg.Gstin}, State={reg.State}, Type={reg.RegistrationType}, EffectiveFrom={reg.EffectiveFrom:yyyy-MM-dd}, IsActive={reg.IsActive}");
            }
        }
        catch (Exception ex)
        {
            Console.WriteLine($"ERROR: {ex.Message}");
        }
        Console.WriteLine();

        // Step 3: Stock masters (with HSN/Unit)
        Console.WriteLine("--- STOCK MASTERS ---");
        IReadOnlyList<StockMaster> stockMasters = new List<StockMaster>();
        try
        {
            stockMasters = await dataSource.GetStockMastersVerifiedAsync(Url, CompanyName, ExpectedGuid, ct);
            foreach (var sm in stockMasters)
            {
                Console.WriteLine($"Name={sm.Name}, Hsn={sm.Hsn} (source={sm.HsnSource}), Unit={sm.Unit}, ParentGroup={sm.ParentGroup}, GstClass={sm.GstClassification}");
            }
        }
        catch (Exception ex)
        {
            Console.WriteLine($"ERROR: {ex.Message}");
        }
        Console.WriteLine();

        // Step 4: Units of measure
        Console.WriteLine("--- UNITS OF MEASURE ---");
        IReadOnlyList<UnitOfMeasure> units = new List<UnitOfMeasure>();
        try
        {
            units = await dataSource.GetUnitsOfMeasureVerifiedAsync(Url, CompanyName, ExpectedGuid, ct);
            foreach (var u in units)
            {
                Console.WriteLine($"Name={u.Name}, Symbol={u.Symbol}, FormalName={u.FormalName}, Uqc={u.Uqc}");
            }
        }
        catch (Exception ex)
        {
            Console.WriteLine($"ERROR: {ex.Message}");
        }
        Console.WriteLine();

        // Step 5: Save raw XML for Junior Shirt stock item
        Console.WriteLine("--- RAW STOCK ITEM XML FOR JUNIOR SHIRT ---");
        await SaveRawStockItemXml(dataSource, Url, CompanyName, ExpectedGuid, ct);
        Console.WriteLine();

        // Step 6: Raw GST/TaxUnit XML
        Console.WriteLine("--- RAW TAXUNIT XML ---");
        await SaveRawTaxUnitXml(dataSource, Url, CompanyName, ExpectedGuid, ct);
        Console.WriteLine();

        // Summary
        Console.WriteLine("=== SUMMARY ===");
        Console.WriteLine($"Company name matches: {(company?.Name == CompanyName ? "YES" : "NO")}");
        Console.WriteLine($"Company GUID matches: {(string.Equals(company?.Guid, ExpectedGuid, StringComparison.OrdinalIgnoreCase) ? "YES" : "NO")}");
        Console.WriteLine($"Company GSTIN field: '{company?.Gstin ?? "NULL"}'");
        Console.WriteLine($"GST registrations found: {gstRegs.Count}");
        if (gstRegs.Any())
        {
            var best = gstRegs.OrderBy(r => r.EffectiveFrom ?? DateTime.MaxValue).Last();
            Console.WriteLine($"Best GST registration: Gstin={best.Gstin}, State={best.State}, Type={best.RegistrationType}");
        }
        var juniorShirt = stockMasters.FirstOrDefault(s => s.Name.Contains("Junior", StringComparison.OrdinalIgnoreCase) || s.Name.Contains("Juniour", StringComparison.OrdinalIgnoreCase));
        if (juniorShirt != null)
        {
            Console.WriteLine($"Junior Shirt HSN: '{juniorShirt.Hsn}' (source={juniorShirt.HsnSource})");
            Console.WriteLine($"Junior Shirt Unit: '{juniorShirt.Unit}'");
            Console.WriteLine($"Junior Shirt ParentGroup: '{juniorShirt.ParentGroup}'");
        }
        else
        {
            Console.WriteLine("Junior Shirt NOT FOUND in stock masters");
            foreach (var sm in stockMasters)
                Console.WriteLine($"  Available: {sm.Name} (Hsn={sm.Hsn}, Unit={sm.Unit})");
        }
    }

    static async Task SaveRawStockItemXml(XmlTallyDataSource dataSource, string url, string companyName, string expectedGuid, CancellationToken ct)
    {
        var verifiedCompany = await dataSource.GetType().GetProperty("VerifyCompanyAsync") != null ? 
            null : default;
        // We need to access private methods - instead, build the request directly
        var request = BuildCollectionRequest("StockFlowStockItems", "Stock Item", companyName,
            "NAME", "STOCKITEMNAME", "BASEUNITS", "BASEUNIT", "UNIT",
            "GSTHSNCODE", "HSNCODE", "HSNSAC", "HSN", "GSTHSNNAME",
            "PARENT", "PARENTGROUP", "GSTCLASSIFICATION", "GSTAPPLICABLE", "TAXABILITY",
            "GUID", "ALTERID", "OPENINGBALANCE", "CLOSINGBALANCE");

        await SaveRawResponse(url, request);
    }

    static async Task SaveRawTaxUnitXml(XmlTallyDataSource dataSource, string url, string companyName, string expectedGuid, CancellationToken ct)
    {
        var request = BuildCollectionRequest("StockFlowTaxUnits", "TaxUnit", companyName,
            "NAME", "GSTREGNUMBER", "STATENAME", "TAXREGISTRATION",
            "GSTREGISTRATIONDETAILS", "GSTREGISTRATIONDETAILS.LIST",
            "GSTREGISTRATIONDETAILS.LIST.FromDate", "GSTREGISTRATIONDETAILS.LIST.RegistrationType",
            "GSTREGISTRATIONDETAILS.LIST.State", "GSTREGISTRATIONDETAILS.LIST.IsInactive",
            "GSTREGISTRATIONDETAILS.LIST.GSTR1Periodicity");

        await SaveRawResponse(url, request);
    }

    static async Task SaveRawResponse(string url, string xmlContent)
    {
        using var http = new HttpClient();
        using var content = new StringContent(xmlContent, Encoding.UTF8, "text/xml");
        using var response = await http.PostAsync(url, content);
        var responseBody = await response.Content.ReadAsStringAsync();
        var fileName = $"raw_tally_audit_{Guid.NewGuid():N}.xml";
        await File.WriteAllTextAsync(fileName, responseBody);
        Console.WriteLine($"Saved raw response to: {fileName}");
    }

    static string BuildCollectionRequest(string id, string type, string? companyName, params string[] methods)
    {
        var companyVar = string.IsNullOrWhiteSpace(companyName) ? "" : $"<SVCURRENTCOMPANY>{XmlEscape(companyName)}</SVCURRENTCOMPANY>";
        var nativeMethods = string.Join("", methods.Select(m => $"<NATIVEMETHOD>{XmlEscape(m)}</NATIVEMETHOD>"));
        return $@"
<ENVELOPE>
    <HEADER>
        <VERSION>1</VERSION>
        <TALLYREQUEST>Export</TALLYREQUEST>
        <TYPE>Collection</TYPE>
        <ID>{XmlEscape(id)}</ID>
    </HEADER>
    <BODY>
        <DESC>
            <STATICVARIABLES>
                <SVEXPORTFORMAT>$$SysName:XML</SVEXPORTFORMAT>
                {companyVar}
            </STATICVARIABLES>
            <TDL>
                <TDLMESSAGE>
                    <COLLECTION NAME=""{XmlEscape(id)}"" ISMODIFY=""No"">
                        <TYPE>{XmlEscape(type)}</TYPE>
                        {nativeMethods}
                    </COLLECTION>
                </TDLMESSAGE>
            </TDL>
        </DESC>
    </BODY>
</ENVELOPE>";
    }

    static string XmlEscape(string value)
    {
        return SecurityElement.Escape(value) ?? value;
    }
}
