using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;
using System.Xml.Linq;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Sync;

namespace StockFlowTallyAgent.Infrastructure.Http;

internal sealed record OptionalInvoiceReceipt(string CompanyGuid, int MasterId, int Created,
    int Altered, int Deleted, int Exceptions, int Errors);
internal sealed record OptionalInvoiceReadback(string CompanyGuid, int MasterId, string VoucherGuid,
    string VoucherNumber, bool Optional, JsonElement Accounting,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? ProviderOnAccountAmount = null);
internal sealed record OptionalPartyBillWiseProof(string PartyIdentity, bool BillWise, string SourceEpoch, string ProviderSha256);
internal sealed class OptionalInvoiceCompanyUnavailableException()
    : InvalidOperationException("Open only the original approved Tally company before sending this invoice.");

internal sealed class OptionalBillReferenceRequiredException(OptionalPartyBillWiseProof proof)
    : InvalidOperationException("The party requires a bill reference for this invoice.")
{
    public OptionalPartyBillWiseProof Proof { get; } = proof;
}

public partial class XmlTallyDataSource
{
    private static async Task<XDocument> RehearseInvoiceExchange(OutboundInvoice invoice, Guid company, string request,
        Func<string, CancellationToken, Task<XDocument>> mockedExchange, CancellationToken ct, bool native = false)
    {
        var result = await mockedExchange(request, ct);
        if (!native)
            RequireOperationCompany(result, invoice.TallyCompanyName, company);
        else if (result.Root?.Name != "RESPONSE" && result.Root?.Element("HEADER")?.Element("STATUS")?.Value != "1")
            throw new InvalidOperationException("The installed provider returned no successful XML result.");
        return result;
    }

    internal async Task<XDocument> ExchangeInstalledOptionalAsync(string endpoint, string directory, string version, string name, Guid company,
        string request, CancellationToken ct, TallyRuntimeDirectory.Listener? bracketedListener = null)
    {
        var uri = new Uri(endpoint);
        var envelope = XDocument.Parse(request);
        if (!HasExactInvoiceCompany(envelope, name))
            throw new InvalidOperationException("The invoice request must target the original Tally company.");
        var verifyCompany = RequiresInvoiceCompanyFence(envelope, bracketedListener is not null);
        var listener = bracketedListener ?? TallyRuntimeDirectory.ReadListener(uri);
        if (verifyCompany)
        {
            if (listener.Version != version)
                throw new InvalidOperationException("The enrolled Tally release changed.");
            TallyRuntimeDirectory.Verify(uri, directory, listener);
            await RequireInstalledOptionalCompanyAsync(endpoint, name, company, ct, directory);
            TallyRuntimeDirectory.Verify(uri, directory, listener);
        }
        else if (TallyRuntimeDirectory.ReadListener(uri) != bracketedListener)
            throw new InvalidOperationException("The approved Tally process changed during the invoice read.");
        var result = await PostXmlAsync(endpoint, request, ct);
        if (verifyCompany)
        {
            await RequireExactCompanyAsync(endpoint, name, company, ct);
            TallyRuntimeDirectory.Verify(uri, directory, listener);
        }
        else if (TallyRuntimeDirectory.ReadListener(uri) != bracketedListener)
            throw new InvalidOperationException("The approved Tally process changed during the invoice read.");
        return result;
    }

    internal static bool RequiresInvoiceCompanyFence(XDocument request, bool bracketedExport) =>
        !bracketedExport || request.Root?.Element("HEADER")?.Element("TALLYREQUEST")?.Value is not ("Export" or "Export Data");

    internal static bool HasExactInvoiceCompany(XDocument request, string name)
    {
        var body = request.Root?.Element("BODY");
        var operation = request.Root?.Element("HEADER")?.Element("TALLYREQUEST")?.Value;
        var description = operation switch
        {
            "Import Data" => body?.Element("IMPORTDATA")?.Element("REQUESTDESC"),
            "Export" or "Export Data" => body?.Element("DESC"),
            _ => null,
        };
        return request.Descendants("SVCURRENTCOMPANY").ToArray() is [var target]
            && target.Parent == description?.Element("STATICVARIABLES") && target.Value == name;
    }

    internal async Task<CompanyXmlObservation> RequireInstalledOptionalCompanyAsync(string endpoint, string name, Guid company, CancellationToken ct,
        string? directory = null)
    {
        try
        {
            var companies = await ReadOpenCompaniesAsync(endpoint, ct);
            var target = RequireUnambiguousOpenCompany(companies, name, company);
            if (directory is null) return target;
            target = await ObserveCompanyCoreAsync(endpoint, name, ct, includeFiscal: true);
            if (target.Guid != company || target.Company != name || target.CompanyNumber is not { Length: > 0 } number
                || Path.GetFileName(Path.TrimEndingDirectorySeparator(directory)) != number)
                throw new OptionalInvoiceCompanyUnavailableException();
            return target;
        }
        catch (AmbiguousTallyCompanyException) { throw new OptionalInvoiceCompanyUnavailableException(); }
    }

    internal async Task<XDocument> CaptureInstalledItemInvoiceAsync(string endpoint, CompanyXmlObservation company,
        DateTime date, int masterId, string expectedIdentity, CancellationToken ct)
    {
        if (masterId <= 0 || MasterCaptureSync.NormalizeRecordIdentity(expectedIdentity, company.Guid) != expectedIdentity)
            throw new InvalidDataException("An exact company-scoped voucher identity is required.");
        await RequireExactCompanyAsync(endpoint, company.Company, company.Guid, ct);
        var document = await PostXmlAsync(endpoint,
            BuildVoucherCollectionRequest(date, date, company.Company, masterId: masterId, observation: true), ct);
        await RequireExactCompanyAsync(endpoint, company.Company, company.Guid, ct);
        var rows = CollectionRows(document, "VOUCHER", native: true);
        if (rows.Count != 1 || UniqueField(rows[0], "MASTERID") != masterId.ToString(CultureInfo.InvariantCulture)
            || UniqueField(rows[0], "GUID") != expectedIdentity
            || UniqueField(rows[0], "DATE") != date.ToString("yyyyMMdd", CultureInfo.InvariantCulture))
            throw new InvalidDataException("The provider did not return the exact reference voucher.");
        return document;
    }

    private static List<XElement> CollectionRows(XDocument response, string element, bool native = false)
    {
        var collections = response.Descendants("COLLECTION").ToList();
        if (collections.Count != 1)
            throw new InvalidOperationException("The response lacks an unambiguous result collection.");
        var rows = collections[0].Elements(element).ToList();
        if (rows.Count != (native ? MasterObjects(response, element) : response.Descendants(element)).Count())
            throw new InvalidOperationException("The response contains records outside the selected result collection.");
        return rows;
    }

    private static string UniqueField(XElement row, string element)
    {
        var values = row.Elements(element).ToList();
        if (values.Count != 1)
            throw new InvalidOperationException("The response lacks an unambiguous voucher or master field.");
        return values[0].Value.Trim();
    }

    private static string? ObservationField(XElement row, string field) =>
        row.Elements(field).Take(2).ToArray() is [var value] ? value.Value.Trim() : null;

    private static Guid StableGuid(string value)
    {
        if (!Guid.TryParse(value, out var id) || id == Guid.Empty)
            throw new InvalidOperationException("The response lacks a stable GUID.");
        return id;
    }

    internal static async Task CheckOptionalInvoicePreflightAsync(OutboundInvoice invoice, JsonElement approved, Guid company,
        Func<string, CancellationToken, Task<XDocument>> mockedExchange, CancellationToken ct, bool native = false,
        bool reuseSetup = false)
    {
        var companyName = invoice.TallyCompanyName;
        var facts = approved.GetProperty("approval_facts");
        var verifyStockLocation = native && invoice.InvoiceRepresentation == "INVENTORY"
            && approved.TryGetProperty("stock_allocation", out _);
        var soleLocation = approved.TryGetProperty("installed_gst_item_invoice", out var itemProfile)
            && itemProfile.TryGetProperty("location_basis", out var basis) && basis.GetString() == "SOLE_COMPANY_GODOWN";
        if (verifyStockLocation && (!reuseSetup || soleLocation))
            await VerifyOptionalStockLocationAsync(invoice, approved.GetProperty("stock_allocation"), company, mockedExchange, ct,
                soleLocation: soleLocation);
        var installedGstPilot = native && approved.TryGetProperty("installed_gst_item_invoice", out _);
        var recurringGstInvoice = UsesVerifiedGstProfile(approved, native);
        var accounting = UsesVerifiedAccountingProfile(approved, native);
        string[] ledgerFields = recurringGstInvoice || accounting
            ? ["Name", "GUID", "LedGSTRegDetails", "CountryName", "CountryOfResidence", "LedStateName", "StateName"]
            : ["Name", "GUID"];
        if (accounting) ledgerFields = [.. ledgerFields, "AffectsStock"];
        if (installedGstPilot && !invoice.TallyManagesBillAllocations)
            ledgerFields = [.. ledgerFields, "IsBillWiseOn", .. (recurringGstInvoice ? new[] { "BillCreditPeriod" } : [])];
        var ledgerRequest = BuildCollectionRequest("StockFlowLedgers", "Ledger", companyName, ledgerFields);
        if (recurringGstInvoice || accounting)
        {
            var identities = facts.GetProperty("ledgers").EnumerateArray()
                .Where(row => !reuseSetup || row.GetProperty("guid").GetString() == facts.GetProperty("ledger_guid").GetString()
                    || accounting && row.GetProperty("name").GetString() == invoice.SalesLedger)
                .Select(row => MasterCaptureSync.RecordIdentity(row.GetProperty("guid").GetString()!, company)).Distinct().ToArray();
            if (identities.Length is < 1 or > 8)
                throw new InvalidOperationException("The invoice requires a bounded set of ledger identities.");
            ledgerRequest = WithVoucherFilter(ledgerRequest, string.Join(" OR ", identities.Select(id => $"$GUID = \"{id}\"")));
        }
        var ledgerResult = await RehearseInvoiceExchange(invoice, company,
            ledgerRequest, mockedExchange, ct, native);
        var ledgerRows = CollectionRows(ledgerResult, "LEDGER", native);
        if (!reuseSetup)
            foreach (var ledger in facts.GetProperty("ledgers").EnumerateArray())
                RequireMaster(ledgerRows, ledger.GetProperty("name").GetString(), ledger.GetProperty("guid").GetString(), company);
        if (accounting)
        {
            var sale = facts.GetProperty("ledgers").EnumerateArray().Single(row => row.GetProperty("name").GetString() == invoice.SalesLedger);
            var ledger = RequireMaster(ledgerRows, invoice.SalesLedger, sale.GetProperty("guid").GetString(), company);
            if (ParseOptionalFlag(UniqueField(ledger, "AFFECTSSTOCK")) != false)
                throw new InvalidOperationException("Tally did not confirm the Accounting Invoice Sales ledger leaves stock unchanged.");
        }
        if (installedGstPilot || accounting)
        {
            var party = RequireMaster(ledgerRows, invoice.LedgerName, facts.GetProperty("ledger_guid").GetString(), company);
            if (recurringGstInvoice || accounting)
            {
                var invoiceDate = DateTime.ParseExact(invoice.InvoiceDate, "yyyy-MM-dd", CultureInfo.InvariantCulture);
                var registration = EffectiveInvoiceMasterHistory(party, "LEDGSTREGDETAILS.LIST", invoiceDate);
                var country = DirectValue(party, "COUNTRYNAME");
                var residence = DirectValue(party, "COUNTRYOFRESIDENCE");
                var state = DirectValue(registration, "STATE");
                var buyerState = state;
                if (buyerState.Length == 0 && invoice.PartyLocation is not null)
                {
                    var states = new[] { DirectValue(party, "LEDSTATENAME"), DirectValue(party, "STATENAME") }
                        .Where(value => value is not ("" or "Not Applicable")).Distinct(StringComparer.Ordinal).ToArray();
                    if (states.Length == 1) buyerState = states[0];
                }
                if (registration is null || !Exact(DirectValue(registration, "GSTIN"), invoice.CustomerGstin)
                    || !Exact(InvoicePartyRegistration(DirectValue(registration, "GSTREGISTRATIONTYPE")), invoice.GstRegistrationType)
                    || !Exact(FirstNonEmpty(DirectValue(registration, "PLACEOFSUPPLY"), state), invoice.PlaceOfSupply)
                    || (invoice.PartyLocation is { } location
                        ? !Exact(location.Country, "India") || !Exact(buyerState, location.State)
                        : state.Length != 0 && !Exact(state, invoice.PlaceOfSupply))
                    || !Exact(FirstNonEmpty(country, residence), "India")
                    || residence.Length != 0 && !Exact(residence, "India"))
                    throw new InvalidOperationException("The current party GST registration differs from the approved invoice.");
            }
            if (!invoice.TallyManagesBillAllocations)
                VerifyLegacyOptionalBillTracking(invoice, facts, recurringGstInvoice, ledgerResult, party);
        }

        if (!reuseSetup)
            await VerifyOptionalInvoiceMastersAsync(invoice, approved, company, mockedExchange, ct, native);

        var query = BuildVoucherCollectionRequest(null, null, companyName, metadataOnly: true);
        if (native)
        {
            if (!IsApprovedInvoiceReference(invoice.ExternalReference, approved.GetProperty("invoice_id").GetInt64()))
                throw new InvalidOperationException("The invoice reference is outside the approved identity.");
            query = WithVoucherFilter(query, $"$Reference = \"{invoice.ExternalReference}\"");
        }
        var candidates = await RehearseInvoiceExchange(invoice, company, query, mockedExchange, ct, native);
        if (CollectionRows(candidates, "VOUCHER", native).Any(row => native || UniqueField(row, "REFERENCE") == invoice.ExternalReference))
            throw new InvalidOperationException("An existing voucher candidate requires review before CREATE.");
    }

    private static void VerifyLegacyOptionalBillTracking(OutboundInvoice invoice, JsonElement facts,
        bool recurringGstInvoice, XDocument ledgerResult, XElement party)
    {
        var billWise = ParseOptionalFlag(UniqueField(party, "ISBILLWISEON"));
        if (recurringGstInvoice && billWise == true &&
            party.Elements("BILLCREDITPERIOD").Any(field => !string.IsNullOrWhiteSpace(field.Value)))
            throw new InvalidOperationException("The current party credit period requires verified due-date support.");
        if (billWise == invoice.PartyBillWise)
            return;
        if (recurringGstInvoice && billWise == true && !invoice.PartyBillWise &&
            facts.TryGetProperty("installed_gst_item_invoice", out var profile) &&
            profile.GetProperty("source_epoch").GetString() is { Length: > 0 } epoch)
        {
            var digest = Convert.ToHexString(SHA256.HashData(
                Encoding.UTF8.GetBytes(ledgerResult.ToString(SaveOptions.DisableFormatting)))).ToLowerInvariant();
            throw new OptionalBillReferenceRequiredException(new OptionalPartyBillWiseProof(
                facts.GetProperty("ledger_guid").GetString()!, true, epoch, digest));
        }
        throw new InvalidOperationException("The party's bill-wise configuration differs from the approved invoice.");
    }

    private static async Task VerifyOptionalInvoiceMastersAsync(OutboundInvoice invoice, JsonElement approved, Guid company,
        Func<string, CancellationToken, Task<XDocument>> mockedExchange, CancellationToken ct, bool native)
    {
        var companyName = invoice.TallyCompanyName;
        var facts = approved.GetProperty("approval_facts");
        var installedGstPilot = native && approved.TryGetProperty("installed_gst_item_invoice", out _);
        var verifyStockLocation = native && approved.TryGetProperty("stock_allocation", out _);
        var recurringGstInvoice = UsesVerifiedGstProfile(approved, native);
        var accounting = UsesVerifiedAccountingProfile(approved, native);
        var voucherTypes = await RehearseInvoiceExchange(invoice, company,
            BuildVoucherTypeCollectionRequest(companyName, includeClasses: invoice.VoucherClass.Length != 0, includeStockEffect: accounting),
            mockedExchange, ct, native);
        var typeFacts = facts.GetProperty("voucher");
        var voucherType = RequireMaster(CollectionRows(voucherTypes, "VOUCHERTYPE", native), invoice.VoucherType,
            typeFacts.GetProperty("guid").GetString(), company);
        var ledgerOnlyTest = invoice.InvoiceRepresentation == "ACCOUNTING" && invoice.InvoiceTaxMode == "NO_GST_TEST";
        var inventoryField = ObservationField(voucherType, "ISINVENTORYVOUCHER");
        var implicitItemType = installedGstPilot && voucherType.Elements("ISINVENTORYVOUCHER").Count() <= 1 &&
            string.IsNullOrEmpty(inventoryField) && typeFacts.GetProperty("inventory").ValueKind == JsonValueKind.Null;
        var approvedStandardLayout = implicitItemType && invoice.VoucherClass.Length > 0
            && approved.TryGetProperty("installed_gst_item_invoice", out var itemProfile)
            && itemProfile.TryGetProperty("location_basis", out var basis)
            && basis.GetString() == "SOLE_COMPANY_GODOWN" && UniqueField(voucherType, "PARENT") == "Sales";
        var requireItemWitness = implicitItemType && !approvedStandardLayout;
        if (EffectiveVoucherNumbering(voucherType) != typeFacts.GetProperty("numbering_method").GetString()
            || accounting && (UniqueField(voucherType, "PARENT") != "Sales"
                || ParseOptionalFlag(ObservationField(voucherType, "AFFECTSSTOCK")) == true)
            || !accounting && !ledgerOnlyTest && !requireItemWitness && !approvedStandardLayout &&
            (typeFacts.GetProperty("inventory").ValueKind is not (JsonValueKind.True or JsonValueKind.False)
                || ParseOptionalFlag(inventoryField) != typeFacts.GetProperty("inventory").GetBoolean()))
            throw new InvalidOperationException("The voucher type capability or numbering changed.");
        if (invoice.VoucherClass.Length != 0)
        {
            var approvedClass = facts.GetProperty("voucher_class");
            var current = voucherType.Elements("VOUCHERCLASSLIST.LIST")
                .SingleOrDefault(row => ObservationField(row, "CLASSNAME") == invoice.VoucherClass);
            var sales = current?.Elements("LEDGERFORINVENTORYLIST.LIST").Where(row => row.HasElements).ToArray();
            var tax = current?.Elements("LEDGERENTRIESLIST.LIST")
                .Where(row => ObservationField(row, "METHODTYPE") == "GST")
                .Select(row => UniqueField(row, "NAME")).Order(StringComparer.Ordinal).ToArray();
            if (approvedClass.GetProperty("name").GetString() != invoice.VoucherClass
                || approvedClass.GetProperty("sales_ledger").GetString() != invoice.SalesLedger
                || sales is not [var ledger] || UniqueField(ledger, "NAME") != invoice.SalesLedger
                || Amount(ledger, "CLASSRATE") != 100m || tax is null
                || !tax.SequenceEqual(approvedClass.GetProperty("tax_ledgers").EnumerateArray().Select(row => row.GetString())
                    .Order(StringComparer.Ordinal)))
                throw new InvalidOperationException("The installed voucher class or its ledger rules changed.");
            if (invoice.RoundOff is { } roundOff)
            {
                var rounds = current!.Elements("LEDGERENTRIESLIST.LIST")
                    .Where(row => ObservationField(row, "METHODTYPE") == "As Total Amount Rounding").ToArray();
                if (rounds is not [var rule] || UniqueField(rule, "NAME") != roundOff.Ledger
                    || UniqueField(rule, "ROUNDTYPE") != "Normal Rounding"
                    || UniqueField(rule, "REMOVEZEROENTRIES") != "Yes" || UniqueField(rule, "LEDGERFROMITEM") != "No")
                    throw new InvalidOperationException("The installed voucher class round-off differs from the approved invoice.");
                var limit = Amount(rule, "ROUNDLIMIT");
                if (limit <= 0m
                    || decimal.Round((invoice.Total - roundOff.Amount) / limit, MidpointRounding.AwayFromZero) * limit != invoice.Total)
                    throw new InvalidOperationException("The installed voucher class round-off differs from the approved invoice.");
            }
        }
        if (accounting) return;

        var ledgerNil = UsesLedgerNilRate(approved);
        if (ledgerNil && (!recurringGstInvoice || invoice.GstTreatment != "NIL" || invoice.VoucherClass.Length != 0))
            throw new InvalidOperationException("The approved Nil Rated ledger proof does not apply to this invoice.");
        if (requireItemWitness || ledgerNil)
        {
            var pilot = facts.GetProperty("installed_gst_item_invoice");
            var referenceDate = pilot.TryGetProperty("reference_voucher_date", out var verifiedDate)
                ? verifiedDate.GetString() : pilot.GetProperty("voucher_date").GetString();
            var date = DateTime.ParseExact(referenceDate!, "yyyy-MM-dd", CultureInfo.InvariantCulture);
            var referenceId = pilot.GetProperty("reference_master_id").GetInt32();
            var referenceRequest = ledgerNil ? ExactInvoiceObject(companyName, referenceId) : BuildVoucherCollectionRequest(
                date, date, companyName, masterId: referenceId, observation: true);
            var witness = await RehearseInvoiceExchange(invoice, company, referenceRequest, mockedExchange, ct, native: true);
            var sale = ledgerNil ? ReadExactInvoiceObject(witness, referenceId)
                : CollectionRows(witness, "VOUCHER", native: true).Single();
            var lines = approved.GetProperty("grouped_lines").EnumerateArray().ToArray();
            var referenceItems = lines.Length == 0 ? [] : InvoiceStockLines(sale, invoice.Lines[0].StockItemName);
            if (UniqueField(sale, "GUID") != pilot.GetProperty("reference_voucher_guid").GetString()
                || ledgerNil && (ObservationField(sale, "ISOPTIONAL") != "No"
                    || ObservationField(sale, "VCHGSTSTATUSISINCLUDED") != "Yes"
                    || ObservationField(sale, "VCHGSTSTATUSISUNCERTAIN") != "No"
                    || referenceItems.Length != sale.Elements().Count(row => row.HasElements &&
                        row.Name.LocalName is "ALLINVENTORYENTRIES.LIST" or "INVENTORYENTRIES.LIST"))
                || UniqueField(sale, "DATE") != date.ToString("yyyyMMdd", CultureInfo.InvariantCulture)
                || UniqueField(sale, "VOUCHERTYPENAME") != invoice.VoucherType || !MatchesInvoiceClass(sale, invoice.VoucherClass)
                || UniqueField(sale, "VCHENTRYMODE") != "Item Invoice" || ParseOptionalFlag(UniqueField(sale, "ISINVOICE")) != true
                || ParseOptionalFlag(UniqueField(sale, "ISCANCELLED")) != false || ParseOptionalFlag(UniqueField(sale, "ISDELETED")) != false
                || referenceItems.Length == 0 || lines.Length == 0
                || referenceItems.Any(row => lines.Any(line =>
                    UniqueField(row, "STOCKITEMNAME") != line.GetProperty("tally_stock_item_name").GetString()
                    || (ledgerNil ? !MatchesLedgerNilRate(row, invoice.SalesLedger, line.GetProperty("hsn").GetString())
                                  : !InstalledInvoiceLineTaxMatches(row, line, invoice.GstTreatment)))))
                throw new InvalidOperationException("The installed reference no longer proves this GST Item Invoice contract.");
        }

        if (ledgerNil)
        {
            var ledger = facts.GetProperty("ledgers").EnumerateArray()
                .Single(entry => entry.GetProperty("name").GetString() == invoice.SalesLedger);
            var id = MasterCaptureSync.RecordIdentity(ledger.GetProperty("guid").GetString()!, company);
            var request = BuildCollectionRequest("StockFlowInvoiceSalesRate", "Ledger", companyName,
                "Name", "GUID", "GSTTypeOfSupply", "GSTDetails", "HSNDetails",
                "GSTDetails.StatewiseDetails.RateDetails.GSTRate", "GSTDetails.StatewiseDetails.RateDetails.GSTRatePerUnit");
            var current = await RehearseInvoiceExchange(invoice, company, WithVoucherFilter(request, $"$GUID = \"{id}\""),
                mockedExchange, ct, native: true);
            var currentSales = RequireMaster(CollectionRows(current, "LEDGER", native: true), invoice.SalesLedger, id, company);
            var invoiceDay = DateTime.ParseExact(invoice.InvoiceDate, "yyyy-MM-dd", CultureInfo.InvariantCulture);
            var activeRate = EffectiveInvoiceMasterHistory(currentSales, "GSTDETAILS.LIST", invoiceDay);
            var activeHsn = EffectiveInvoiceMasterHistory(currentSales, "HSNDETAILS.LIST", invoiceDay);
            var effective = activeRate is null ? null : ObservationField(activeRate, "APPLICABLEFROM");
            if (ObservationField(currentSales, "GSTTYPEOFSUPPLY")?.TrimStart('\u0004').Trim() != "Goods"
                || activeHsn is null || ObservationField(activeHsn, "SRCOFHSNDETAILS") != "As per Company/Group"
                || effective is null || !DateTime.TryParseExact(effective, "yyyyMMdd", CultureInfo.InvariantCulture,
                    DateTimeStyles.None, out var from)
                || !DateTime.TryParseExact(facts.GetProperty("installed_gst_item_invoice")
                    .GetProperty("reference_voucher_date").GetString(), "yyyy-MM-dd", CultureInfo.InvariantCulture,
                    DateTimeStyles.None, out var witnessDay) || from > witnessDay)
                throw new InvalidOperationException("The Sales ledger GST treatment or HSN source changed.");
            RequireCurrentInvoiceTaxRates(currentSales, default, invoice.InvoiceDate, "NIL");
        }

        var linesWithStock = approved.GetProperty("grouped_lines").EnumerateArray().ToArray();
        if (ledgerOnlyTest && linesWithStock.All(line =>
                !line.TryGetProperty("verified_tally_stock_identity", out var identity) ||
                string.IsNullOrWhiteSpace(identity.GetString())))
            return;
        var stockRequest = BuildStockItemCollectionRequest(companyName);
        if (recurringGstInvoice || verifyStockLocation)
        {
            var contract = approved.GetProperty(verifyStockLocation ? "stock_allocation" : "installed_gst_item_invoice");
            var id = MasterCaptureSync.RecordIdentity(contract
                .GetProperty("stock_identity").GetString()!, company);
            string[] fields = ["Name", "GUID", "BaseUnits", "GSTHSNCode", "GSTDetails", "GSTApplicable", "IsNonGSTGoods",
                "GSTDetails.StatewiseDetails.RateDetails.GSTRate", "GSTDetails.StatewiseDetails.RateDetails.GSTRatePerUnit"];
            if (recurringGstInvoice) fields = [.. fields, "HSNDetails.LIST"];
            stockRequest = WithVoucherFilter(BuildCollectionRequest("StockFlowInvoiceStock", "StockItem", companyName,
                verifyStockLocation ? [..fields, "IsBatchWiseOn"] : fields),
                $"$GUID = \"{id}\"");
        }
        var stockItems = await RehearseInvoiceExchange(invoice, company, stockRequest,
            mockedExchange, ct, native);
        var stockRows = CollectionRows(stockItems, "STOCKITEM", native);
        foreach (var line in linesWithStock)
        {
            var stock = RequireMaster(stockRows, line.GetProperty("tally_stock_item_name").GetString(),
                line.GetProperty("verified_tally_stock_identity").GetString(), company);
            if (UniqueField(stock, "BASEUNITS") != line.GetProperty("unit").GetString()
                || invoice.GstTreatment != "NON_GST" &&
                (recurringGstInvoice ? ExplicitInvoiceHsn(stock, invoice.InvoiceDate) : UniqueField(stock, "GSTHSNCODE"))
                    != line.GetProperty("hsn").GetString())
                throw new InvalidOperationException("The approved stock unit or HSN changed.");
            if (verifyStockLocation && UniqueField(stock, "ISBATCHWISEON") != "No")
                throw new InvalidOperationException("The approved item batch-management setting changed.");
            if (recurringGstInvoice && !ledgerNil)
                RequireCurrentInvoiceTaxRates(stock, line, invoice.InvoiceDate, invoice.GstTreatment);
        }

    }

    internal static async Task VerifyOptionalStockLocationAsync(OutboundInvoice invoice, JsonElement allocation, Guid company,
        Func<string, CancellationToken, Task<XDocument>> exchange, CancellationToken ct, bool soleLocation = false)
    {
        if (invoice.InvoiceRepresentation != "INVENTORY" ||
            invoice.Godown != allocation.GetProperty("godown").GetString() ||
            invoice.BatchName != allocation.GetProperty("batch").GetString() ||
            invoice.TrackingNumber != allocation.GetProperty("tracking").GetString() ||
            new[] { invoice.Godown, invoice.BatchName, invoice.TrackingNumber }.Any(string.IsNullOrWhiteSpace))
            throw new InvalidOperationException("The invoice allocation differs from the approved stock location, batch or tracking.");
        var id = MasterCaptureSync.RecordIdentity(allocation.GetProperty("godown_identity").GetString()!, company);
        var request = soleLocation ? InvoiceGodownCensus(invoice.TallyCompanyName)
            : WithVoucherFilter(BuildCollectionRequest("StockFlowInvoiceGodown", "Godown", invoice.TallyCompanyName, "Name", "GUID"),
                $"$GUID = \"{id}\"");
        var response = await RehearseInvoiceExchange(invoice, company, request,
            exchange, ct, native: true);
        var rows = CollectionRows(response, "GODOWN", native: true);
        if (rows.Count != 1)
            throw new InvalidOperationException("Tally did not return the exact approved stock location.");
        var location = RequireMaster(rows, invoice.Godown, id, company);
        if (soleLocation && (!StoresOwnStock(location) || invoice.BatchName != "Primary Batch" || invoice.TrackingNumber != "Not Applicable"))
            throw new InvalidOperationException("The sole stock location or its inventory settings changed before sending.");
    }

    private static string InvoiceGodownCensus(string companyName)
    {
        var request = XDocument.Parse(BuildCollectionRequest("StockFlowInvoiceGodowns", "Godown", companyName,
            "Name", "GUID", "HasNoSpace", "IsInternal", "IsExternal"));
        request.Descendants("COLLECTION").Single().Add(new XElement("MAX", 2));
        return request.ToString(SaveOptions.DisableFormatting);
    }

    private static bool StoresOwnStock(XElement location) =>
        new[] { "HASNOSPACE", "ISINTERNAL", "ISEXTERNAL" }.All(field => ObservationField(location, field) == "No");

    private static XElement[] InvoiceStockLines(XElement voucher, string item) => voucher.Elements()
        .Where(row => row.HasElements && row.Name.LocalName is "ALLINVENTORYENTRIES.LIST" or "INVENTORYENTRIES.LIST")
        .Where(row => ObservationField(row, "STOCKITEMNAME") == item).ToArray();

    private static string ExactInvoiceObject(string company, int masterId) => $"""
        <ENVELOPE><HEADER><VERSION>1</VERSION><TALLYREQUEST>Export</TALLYREQUEST><TYPE>Object</TYPE>
        <SUBTYPE>Voucher</SUBTYPE><ID TYPE="Name">ID:{masterId.ToString(CultureInfo.InvariantCulture)}</ID>
        </HEADER><BODY><DESC><STATICVARIABLES><SVCURRENTCOMPANY>{XmlEscape(company)}</SVCURRENTCOMPANY>
        <SVEXPORTFORMAT>$$SysName:XML</SVEXPORTFORMAT></STATICVARIABLES><FETCHLIST><FETCH>*</FETCH>
        </FETCHLIST></DESC></BODY></ENVELOPE>
        """;

    internal static XElement ReadExactInvoiceObject(XDocument response, int masterId)
    {
        var envelope = response.Root;
        if (envelope?.Name != "ENVELOPE" || envelope.Elements("HEADER").ToArray() is not [var header]
            || ObservationField(header, "STATUS") != "1" || envelope.Elements("BODY").ToArray() is not [var body]
            || body.Elements("DATA").ToArray() is not [var data]
            || data.Elements().ToArray() is not [var message] || message.Name != "TALLYMESSAGE"
            || message.Elements().ToArray() is not [var voucher] || voucher.Name != "VOUCHER"
            || MasterObjects(response, "VOUCHER").Count() != 1
            || ObservationField(voucher, "MASTERID") != masterId.ToString(CultureInfo.InvariantCulture))
            throw new InvalidDataException("Tally did not return the requested voucher in an exact object export.");
        return voucher;
    }

    internal async Task<Dictionary<string, string>> CaptureInvoiceLayoutAsync(string endpoint,
        CompanyXmlObservation company, string type, string voucherClass, string item, DateTime until,
        JsonElement hints, CancellationToken ct, bool companyAlreadyVerified = false, string? nilRateLedger = null)
    {
        var result = new Dictionary<string, string>();
        if (hints.ValueKind != JsonValueKind.Array || hints.GetArrayLength() > 3) return result;
        var identities = new Dictionary<int, (string Guid, DateTime Date)>();
        foreach (var candidate in hints.EnumerateArray())
        {
            var identity = candidate.GetProperty("guid").GetString();
            if (candidate.GetProperty("master").TryGetInt32(out var masterId) && masterId > 0
                && identity is not null && MasterCaptureSync.NormalizeRecordIdentity(identity, company.Guid) == identity
                && DateTime.TryParseExact(candidate.GetProperty("date").GetString(), "yyyy-MM-dd", CultureInfo.InvariantCulture,
                    DateTimeStyles.None, out var date) && date <= until)
                identities.TryAdd(masterId, (identity, date));
        }

        var vouchers = new List<XElement>();
        if (identities.Count > 0)
        {
            var from = identities.Values.Min(row => row.Date);
            var to = identities.Values.Max(row => row.Date);
            var query = BuildCollectionRequest("StockFlowInvoiceLayoutWitnesses", "Voucher", company.Company,
                [("SVFROMDATE", from.ToString("yyyyMMdd", CultureInfo.InvariantCulture)),
                 ("SVTODATE", to.ToString("yyyyMMdd", CultureInfo.InvariantCulture))],
                "GUID", "MasterID", "Date", "VoucherTypeName", "ClassName", "VchEntryMode", "IsInvoice",
                "IsOptional", "IsCancelled", "IsDeleted", "AllInventoryEntries", "InventoryEntries");
            var filter = string.Join(" OR ", identities.Keys.Select(id => FormattableString.Invariant($"$MasterID = {id}")));
            if (!companyAlreadyVerified)
                await RequireExactCompanyAsync(endpoint, company.Company, company.Guid, ct);
            if (nilRateLedger is null)
                vouchers = CollectionRows(await PostXmlAsync(endpoint, WithVoucherFilter(query, filter), ct), "VOUCHER", native: true);
            else
                foreach (var id in identities.Keys)
                {
                    var response = await PostXmlAsync(endpoint, ExactInvoiceObject(company.Company, id), ct);
                    vouchers.Add(ReadExactInvoiceObject(response, id));
                }
            if (!companyAlreadyVerified)
                await RequireExactCompanyAsync(endpoint, company.Company, company.Guid, ct);
        }

        XElement? selectedVoucher = null;
        string[]? selectedAllocation = null;
        foreach (var voucher in vouchers.OrderByDescending(row => nilRateLedger is not null
            && ObservationField(row, "VCHGSTSTATUSISINCLUDED") == "Yes"
            && InvoiceStockLines(row, item).Any(line => ObservationField(line, "GSTLEDGERSOURCE") == nilRateLedger)))
        {
            if (!int.TryParse(ObservationField(voucher, "MASTERID"), NumberStyles.None, CultureInfo.InvariantCulture, out var master)
                || !identities.Remove(master, out var identity) || ObservationField(voucher, "GUID") != identity.Guid)
                throw new InvalidDataException("The provider returned a different or duplicate invoice layout identity.");
            if (ObservationField(voucher, "DATE") != identity.Date.ToString("yyyyMMdd", CultureInfo.InvariantCulture)
                || ObservationField(voucher, "VOUCHERTYPENAME") != type || !MatchesInvoiceClass(voucher, voucherClass)
                || ObservationField(voucher, "VCHENTRYMODE") != "Item Invoice" || ObservationField(voucher, "ISINVOICE") != "Yes"
                || ObservationField(voucher, "ISCANCELLED") != "No" || ObservationField(voucher, "ISDELETED") != "No")
                continue;
            var lines = InvoiceStockLines(voucher, item);
            if (lines.Length is < 1 or > 50)
                continue;
            foreach (var line in lines)
            {
                if (line.Elements("BATCHALLOCATIONS.LIST").Where(row => row.HasElements).ToArray() is not [var batch]
                    || new[] { "ACTUALQTY", "BILLEDQTY", "AMOUNT" }.Any(field => ObservationField(line, field) is not { Length: > 0 } value
                        || value != ObservationField(batch, field)))
                    return result;
                string[] allocation = [ObservationField(batch, "GODOWNNAME") ?? "", ObservationField(batch, "BATCHNAME") ?? "",
                    ObservationField(batch, "TRACKINGNUMBER") ?? ""];
                if (allocation.Any(value => value.Length is < 1 or > 120 || value.Any(char.IsControl))
                    || selectedAllocation is not null && !selectedAllocation.SequenceEqual(allocation, StringComparer.Ordinal))
                    return result;
                selectedAllocation = allocation;
            }
            selectedVoucher ??= voucher;
        }
        if (selectedVoucher is null || selectedAllocation is null)
        {
            var locations = CollectionRows(await PostXmlAsync(endpoint, InvoiceGodownCensus(company.Company), ct), "GODOWN", native: true);
            if (locations is [var sole] && StoresOwnStock(sole))
                result["invoice_godowns"] = new XElement("GODOWNS", sole).ToString(SaveOptions.DisableFormatting);
            return result;
        }
        var name = selectedAllocation[0];
        if (name.Any(character => character is '"' or '\\')) return result;
        var where = BuildCollectionRequest("StockFlowInvoiceLayoutGodown", "Godown", company.Company, "Name", "GUID");
        var found = CollectionRows(await PostXmlAsync(endpoint, WithVoucherFilter(where, $"$Name = \"{name}\""), ct), "GODOWN", native: true);
        if (found is [var exact])
        {
            result["item_invoice_example"] = selectedVoucher.ToString(SaveOptions.DisableFormatting);
            result["example_stock_location"] = exact.ToString(SaveOptions.DisableFormatting);
        }
        return result;
    }

    internal static bool IsApprovedInvoiceReference(string reference, long invoiceId) =>
        reference == FormattableString.Invariant($"stockflow-invoice-{invoiceId}") ||
        Regex.IsMatch(reference, @"\ASF[A-Z2-7]{16}\z", RegexOptions.CultureInvariant);

    internal static bool UsesVerifiedGstProfile(JsonElement approved, bool native) =>
        native && approved.TryGetProperty("installed_gst_item_invoice", out var profile)
        && profile.TryGetProperty("recurring_opt_in", out var recurring) && recurring.ValueKind == JsonValueKind.True;

    internal static bool UsesVerifiedAccountingProfile(JsonElement approved, bool native) =>
        native && approved.TryGetProperty("installed_gst_accounting_invoice", out var profile)
        && profile.TryGetProperty("recurring_opt_in", out var recurring) && recurring.ValueKind == JsonValueKind.True;

    private static XElement? EffectiveInvoiceMasterHistory(XElement master, string collection, DateTime until)
    {
        var revisions = master.Elements(collection).Where(row => row.HasElements).Select(row =>
            {
                var from = DirectValue(row, "APPLICABLEFROM");
                var date = ParseTallyDate(from);
                if (from.Length != 0 && date == DateTime.MinValue)
                    throw new InvalidOperationException("A Tally invoice master history revision has an invalid date.");
                return (Row: row, From: date);
            })
            .Where(row => row.From <= until)
            .OrderByDescending(row => row.From).Take(2).ToArray();
        if (revisions.Length == 2 && revisions[0].From == revisions[1].From)
            throw new InvalidOperationException("A Tally invoice master history has conflicting effective revisions.");
        return revisions.Length == 0 ? null : revisions[0].Row;
    }

    private static string InvoicePartyRegistration(string value) => value.ToUpperInvariant() switch
    {
        "REGULAR TAXABLE" or "REGULAR TAXPAYER" => "Regular",
        "UNREGISTERED CONSUMER" or "UNREGISTERED/CONSUMER" => "Unregistered",
        _ => value,
    };

    private static string ExplicitInvoiceHsn(XElement stock, string invoiceDate)
    {
        var date = DateTime.ParseExact(invoiceDate, "yyyy-MM-dd", CultureInfo.InvariantCulture);
        var active = EffectiveInvoiceMasterHistory(stock, "HSNDETAILS.LIST", date);
        if (active is null || DirectValue(active, "SRCOFHSNDETAILS") != "Specify Details Here")
            throw new InvalidOperationException("Tally did not return an explicit HSN for the invoice date.");
        return UniqueField(active, "HSNCODE");
    }

    private static bool MatchesInvoiceClass(XElement voucher, string voucherClass) =>
        voucher.Elements("CLASSNAME").Count() <= 1 && (ObservationField(voucher, "CLASSNAME") ?? "") == voucherClass;

    private static void RequireCurrentInvoiceTaxRates(XElement stock, JsonElement line, string date, string treatment)
    {
        var invoiceDate = DateTime.ParseExact(date, "yyyy-MM-dd", CultureInfo.InvariantCulture);
        var active = EffectiveInvoiceMasterHistory(stock, "GSTDETAILS.LIST", invoiceDate);
        var taxability = DirectValue(active, "TAXABILITY");
        var zeroTax = treatment is "NON_GST" or "NIL" or "EXEMPT";
        if (zeroTax)
        {
            var applies = treatment switch {
                "NIL" => taxability == "Nil Rated" && DirectValue(active, "SRCOFGSTDETAILS") == "Specify Details Here",
                "EXEMPT" => taxability == "Exempt" && DirectValue(active, "SRCOFGSTDETAILS") == "Specify Details Here",
                _ => (DirectValue(stock, "ISNONGSTGOODS") == "Yes" || DirectValue(stock, "GSTAPPLICABLE").TrimStart('\u0004') == "Not Applicable")
                    && taxability is "" or "Non GST" or "Non-GST" or "Not Applicable",
            };
            if (!applies || active is not null && !HasOnlyZeroGstRates(active))
                throw new InvalidOperationException("The current item does not support the approved zero-tax Sales Rule.");
            return;
        }
        if (active is null || DirectValue(active, "APPLICABLEFROM").Length == 0)
            throw new InvalidOperationException("Tally did not return one effective GST rate history at the invoice date.");
        var state = active.Elements("STATEWISEDETAILS.LIST").Where(row => row.HasElements).SingleOrDefault();
        if (!Exact(DirectValue(active, "SRCOFGSTDETAILS"), "Specify Details Here")
            || !Exact(DirectValue(active, "TAXABILITY"), "Taxable")
            || state is null || !Exact(DirectValue(state, "STATENAME"), "Any")
            || !InstalledItemTaxRatesMatch(state, line)
            || state.Elements("RATEDETAILS.LIST").Where(row => row.HasElements).Any(row =>
                !Exact(UniqueField(row, "GSTRATEVALUATIONTYPE").TrimStart('\u0004'),
                    DirectValue(row, "GSTRATEDUTYHEAD") == "Cess" ? "Not Applicable" : "Based on Value")
                || Amount(row, "GSTRATEPERUNIT") != 0m))
            throw new InvalidOperationException("The current item GST treatment differs from the approved invoice.");
    }

    internal static async Task<string> ReadOptionalClosingStockAsync(OutboundInvoice invoice, JsonElement approved, Guid company,
        Func<string, CancellationToken, Task<XDocument>> exchange, CancellationToken ct, bool checkItemSettings = false)
    {
        var line = approved.GetProperty("grouped_lines")[0];
        var id = MasterCaptureSync.RecordIdentity(line.GetProperty("verified_tally_stock_identity").GetString()!, company);
        var request = BuildCollectionRequest("StockFlowInvoiceClosing", "StockItem", invoice.TallyCompanyName,
            checkItemSettings ? ["Name", "GUID", "ClosingBalance", "BaseUnits", "HSNDetails.LIST", "IsBatchWiseOn"]
                : ["Name", "GUID", "ClosingBalance"]);
        var capture = await RehearseInvoiceExchange(invoice, company, WithVoucherFilter(request, $"$GUID = \"{id}\""),
            exchange, ct, native: true);
        var rows = CollectionRows(capture, "STOCKITEM", native: true);
        if (rows.Count != 1)
            throw new InvalidOperationException("Tally did not return the configured invoice item's closing stock.");
        var item = RequireMaster(rows, line.GetProperty("tally_stock_item_name").GetString(), id, company);
        if (checkItemSettings && (UniqueField(item, "BASEUNITS") != line.GetProperty("unit").GetString()
                || invoice.GstTreatment != "NON_GST" && ExplicitInvoiceHsn(item, invoice.InvoiceDate) != line.GetProperty("hsn").GetString()
                || UniqueField(item, "ISBATCHWISEON") != "No"))
            throw new InvalidOperationException("The approved item unit, HSN or batch setting changed.");
        var balance = UniqueField(item, "CLOSINGBALANCE");
        return balance.Length != 0 ? balance : throw new InvalidOperationException("Tally omitted the closing stock.");
    }

    internal static async Task<string> ReadOptionalImpactAsync(OutboundInvoice invoice, JsonElement approved, Guid company,
        Func<string, CancellationToken, Task<XDocument>> exchange, CancellationToken ct, bool checkItemSettings = false)
    {
        var stock = UsesVerifiedAccountingProfile(approved, native: true) ? null
            : await ReadOptionalClosingStockAsync(invoice, approved, company, exchange, ct, checkItemSettings);
        if (!approved.TryGetProperty("operation_profile", out _))
            return stock ?? throw new InvalidOperationException("The Accounting Invoice is missing its ledger impact profile.");

        var ledgers = approved.GetProperty("approval_facts").GetProperty("ledgers").EnumerateArray().Select(row => new
        {
            Name = row.GetProperty("name").GetString()!,
            Identity = MasterCaptureSync.RecordIdentity(row.GetProperty("guid").GetString(), company)
        }).OrderBy(row => row.Identity, StringComparer.Ordinal).ToArray();
        if (ledgers.Length is < 2 or > 8 || ledgers.Select(row => row.Identity).Distinct().Count() != ledgers.Length)
            throw new InvalidOperationException("The invoice does not identify a bounded set of posting ledgers.");
        var query = BuildCollectionRequest("StockFlowOptionalLedgerBalances", "Ledger", invoice.TallyCompanyName,
            "Name", "GUID", "OpeningBalance", "ClosingBalance");
        var filter = string.Join(" OR ", ledgers.Select(row => $"$GUID = \"{row.Identity}\""));
        var document = await RehearseInvoiceExchange(invoice, company, WithVoucherFilter(query, filter), exchange, ct, native: true);
        var rows = CollectionRows(document, "LEDGER", native: true);
        if (rows.Count != ledgers.Length)
            throw new InvalidOperationException("Tally did not return the exact posting ledgers.");
        var balances = ledgers.Select(ledger =>
        {
            var record = RequireMaster(rows, ledger.Name, ledger.Identity, company);
            return new { ledger.Identity, Opening = UniqueField(record, "OPENINGBALANCE"),
                Closing = UniqueField(record, "CLOSINGBALANCE") };
        }).ToArray();
        return JsonSerializer.Serialize(new { stock, balances });
    }

    private static XElement RequireMaster(List<XElement> rows, string? name, string? identity, Guid company)
    {
        var expected = MasterCaptureSync.NormalizeRecordIdentity(identity, company)
            ?? throw new InvalidOperationException("The approved master lacks a stable identity for the company.");
        var matches = rows.Where(row => Exact(row.Attribute("NAME")?.Value ?? row.Element("NAME")?.Value, name) ||
            MasterCaptureSync.NormalizeRecordIdentity(row.Element("GUID")?.Value, company) == expected).ToList();
        if (matches.Count != 1 || !Exact(matches[0].Attribute("NAME")?.Value ?? matches[0].Element("NAME")?.Value, name)
            || MasterCaptureSync.NormalizeRecordIdentity(UniqueField(matches[0], "GUID"), company) != expected)
            throw new InvalidOperationException("The current accounting master differs from the approved identity.");
        return matches[0];
    }

    internal static async Task<OptionalInvoiceReceipt> RehearseOptionalImportAsync(OutboundInvoice invoice, string xml, Guid company,
        Func<string, CancellationToken, Task<XDocument>> mockedExchange, CancellationToken ct, bool native = false)
    {
        var response = await RehearseInvoiceExchange(invoice, company, xml, mockedExchange, ct, native);
        var master = CreatedMasterId(response, "LASTVCHID", "voucher");
        if (UniqueField(response.Root!, "DELETED") != "0" || native && (response.Root?.Name != "RESPONSE"
            || new[] { "CANCELLED", "IGNORED", "COMBINED" }.Any(field => UniqueField(response.Root, field) != "0")))
            throw new InvalidOperationException("The receipt contains unexpected changes or incomplete import counters.");
        return new OptionalInvoiceReceipt(company.ToString("D"), master, 1, 0, 0, 0, 0);
    }

    internal static async Task<OptionalInvoiceReadback?> ObserveInstalledRegularizationAsync(OutboundInvoice invoice,
        JsonElement approved, string expectedXml, Guid company, int masterId, string identity,
        Func<string, CancellationToken, Task<XDocument>> exchange, CancellationToken ct)
    {
        if (masterId <= 0 || !identity.StartsWith($"{company:D}-", StringComparison.Ordinal)
            || MasterCaptureSync.NormalizeRecordIdentity(identity, company) != identity)
            throw new InvalidOperationException("An exact installed voucher identity is required.");
        var metadata = await RehearseInvoiceExchange(invoice, company,
            BuildVoucherCollectionRequest(null, null, invoice.TallyCompanyName, metadataOnly: true, masterId: masterId),
            exchange, ct, native: true);
        var rows = CollectionRows(metadata, "VOUCHER", native: true);
        if (rows.Count == 0) return null;
        if (rows.Count != 1 || UniqueField(rows[0], "MASTERID") != masterId.ToString(CultureInfo.InvariantCulture)
            || MasterCaptureSync.NormalizeRecordIdentity(UniqueField(rows[0], "GUID"), company) != identity)
            throw new InvalidOperationException("The provider did not return the original voucher.");
        if (ParseOptionalFlag(UniqueField(rows[0], "ISOPTIONAL")) != false
            || ParseOptionalFlag(UniqueField(rows[0], "ISCANCELLED")) != false)
            return null;
        return await ReadRehearsedOptionalInvoiceAsync(invoice, approved, expectedXml, company, masterId,
            exchange, ct, native: true, regularVoucherIdentity: identity);
    }

    internal static async Task<OptionalInvoiceReadback> ReadRehearsedOptionalInvoiceAsync(OutboundInvoice invoice,
        JsonElement approved, string xml, Guid company, int masterId,
        Func<string, CancellationToken, Task<XDocument>> mockedExchange, CancellationToken ct, bool native = false,
        string? regularVoucherIdentity = null, bool verifyIdentitiesWithImpact = false)
    {
        var voucherDate = DateTime.ParseExact(invoice.InvoiceDate, "yyyy-MM-dd", CultureInfo.InvariantCulture);
        // The installed export can omit an exact voucher when the requested date is outside its current period.
        var ledgerNil = UsesLedgerNilRate(approved);
        var response = await RehearseInvoiceExchange(invoice, company,
            ledgerNil ? ExactInvoiceObject(invoice.TallyCompanyName, masterId)
                : BuildVoucherCollectionRequest(native ? null : voucherDate, native ? null : voucherDate,
                    invoice.TallyCompanyName, masterId: masterId, observation: native),
            mockedExchange, ct, native);
        var vouchers = ledgerNil ? [ReadExactInvoiceObject(response, masterId)] : CollectionRows(response, "VOUCHER", native);
        if (vouchers.Count != 1 || UniqueField(vouchers[0], "MASTERID") != masterId.ToString(CultureInfo.InvariantCulture))
            throw new InvalidOperationException("Readback does not identify the acknowledged master.");
        var voucher = vouchers[0];
        var rawIdentifier = UniqueField(voucher, "GUID");
        var identifier = native ? MasterCaptureSync.NormalizeRecordIdentity(rawIdentifier, company) : StableGuid(rawIdentifier).ToString("D");
        if (identifier is null || native && !identifier.StartsWith($"{company:D}-", StringComparison.Ordinal))
            throw new InvalidOperationException("The installed voucher does not have the approved company's native identity.");
        if (regularVoucherIdentity is not null && (!native || identifier != regularVoucherIdentity))
            throw new InvalidOperationException("The detailed voucher differs from the original installed voucher.");
        var expected = XDocument.Parse(xml).Descendants("VOUCHER").Single();
        foreach (var field in new[] { "DATE", "VOUCHERTYPENAME", "REFERENCE", "PARTYLEDGERNAME" })
            if (UniqueField(voucher, field) != UniqueField(expected, field))
                throw new InvalidOperationException("Readback voucher identity or accounting representation differs.");
        if (expected.Element("COUNTRYOFRESIDENCE") is not null &&
            new[] { "COUNTRYOFRESIDENCE", "STATENAME", "PLACEOFSUPPLY" }.Any(field =>
                UniqueField(voucher, field) != UniqueField(expected, field)))
            throw new InvalidOperationException("Tally did not retain the approved GST buyer location and place of supply.");
        if (!MatchesInvoiceClass(voucher, invoice.VoucherClass))
            throw new InvalidOperationException("Readback does not prove the approved voucher class.");
        var mode = ObservationField(voucher, "VCHENTRYMODE");
        if (mode != UniqueField(expected, "VCHENTRYMODE") && !(native && string.IsNullOrEmpty(mode)
                && voucher.Elements("VCHENTRYMODE").Count() <= 1
                && UniqueField(voucher, "PERSISTEDVIEW") == UniqueField(expected, "PERSISTEDVIEW")
                && ParseOptionalFlag(UniqueField(voucher, "ISINVOICE")) == true))
            throw new InvalidOperationException("The provider did not retain the approved invoice view.");
        var expectOptional = regularVoucherIdentity is null;
        if (ParseOptionalFlag(UniqueField(voucher, "ISOPTIONAL")) != expectOptional
            || ParseOptionalFlag(UniqueField(voucher, "ISCANCELLED")) != false
            || (native && ParseOptionalFlag(UniqueField(voucher, "ISDELETED")) != false))
            throw new InvalidOperationException("Readback does not prove the required active voucher state.");

        var partyGuid = approved.GetProperty("approval_facts").GetProperty("ledger_guid").GetString();
        var observedParty = ObservationField(voucher, "PARTYLEDGERGUID");
        if (!expectOptional)
        {
            if (voucher.Elements("PARTYLEDGERGUID").Count() > 1
                || !string.IsNullOrEmpty(observedParty) && !MatchesApprovedMaster(observedParty, partyGuid, company))
                throw new InvalidOperationException("Readback does not prove the approved party ledger.");
            await VerifyRegularizationLedgersAsync(invoice, approved, company, mockedExchange, ct);
        }
        else if (native && string.IsNullOrEmpty(observedParty) && voucher.Elements("PARTYLEDGERGUID").Count() <= 1)
        {
            if (!verifyIdentitiesWithImpact)
            {
                var ledgers = await RehearseInvoiceExchange(invoice, company,
                    BuildCollectionRequest("StockFlowLedgers", "Ledger", invoice.TallyCompanyName, "Name", "GUID"),
                    mockedExchange, ct, native);
                RequireMaster(CollectionRows(ledgers, "LEDGER", native), invoice.LedgerName, partyGuid, company);
            }
        }
        else if (!MatchesApprovedMaster(observedParty ?? "", partyGuid, company))
            throw new InvalidOperationException("Readback does not prove the approved party ledger.");

        var lines = approved.GetProperty("grouped_lines").EnumerateArray().ToArray();
        var nativeGstItem = native && approved.TryGetProperty("installed_gst_item_invoice", out _);
        var nativeAccounting = UsesVerifiedAccountingProfile(approved, native);
        string? providerOnAccountAmount = null;
        if (nativeGstItem || nativeAccounting)
        {
            if (nativeGstItem && !verifyIdentitiesWithImpact)
                await CheckInstalledStockIdentities(invoice, lines, company, mockedExchange, ct);
            var accountantOwnsBills = invoice.TallyManagesBillAllocations && invoice.PartyBillWise;
            providerOnAccountAmount = VerifyInstalledItemLedgers(voucher, expected,
                allowProviderOnAccount: accountantOwnsBills && expectOptional,
                allowAccountantNewRefs: accountantOwnsBills && !expectOptional, ledgerOnly: nativeAccounting);
        }
        else
        {
            var nativeLedgerOnly = native && invoice.InvoiceRepresentation == "ACCOUNTING" && invoice.InvoiceTaxMode == "NO_GST_TEST";
            RequireEntries(InvoiceLedgerEntries(voucher, nativeLedgerOnly), expected.Elements("LEDGERENTRIES.LIST"), InitialLedgerMatches);
        }
        if (invoice.RoundOff is { } roundOff)
        {
            var identity = ApprovedRoundOffIdentity(invoice, approved, company);
            var rows = voucher.Elements().Where(row => row.Name.LocalName is "LEDGERENTRIES.LIST" or "ALLLEDGERENTRIES.LIST")
                .Where(row => ObservationField(row, "LEDGERNAME") == roundOff.Ledger);
            if (rows.Any(row => row.Elements("LEDGERGUID").Count() > 1
                    || ObservationField(row, "LEDGERGUID") is { Length: > 0 } guid && !MatchesApprovedMaster(guid, identity, company)))
                throw new InvalidOperationException("The readback round-off ledger differs from the approved identity.");
        }
        CompareInvoiceInventory(voucher, expected, lines, company, nativeGstItem, invoice.GstTreatment,
            nilRateLedger: ledgerNil ? invoice.SalesLedger : null);
        var number = voucher.Elements("VOUCHERNUMBER").Any() ? UniqueField(voucher, "VOUCHERNUMBER") : "";
        return new OptionalInvoiceReadback(company.ToString("D"), masterId, identifier, number, expectOptional,
            JsonSerializer.SerializeToElement(ApprovedInvoiceAccounting(invoice, approved)), providerOnAccountAmount);
    }

    private static async Task VerifyRegularizationLedgersAsync(OutboundInvoice invoice, JsonElement approved, Guid company,
        Func<string, CancellationToken, Task<XDocument>> exchange, CancellationToken ct)
    {
        var ledgers = approved.GetProperty("approval_facts").GetProperty("ledgers").EnumerateArray().Select(row => new
        {
            Name = row.GetProperty("name").GetString()!,
            Identity = MasterCaptureSync.RecordIdentity(row.GetProperty("guid").GetString(), company)
        }).ToArray();
        if (ledgers.Length is < 2 or > 8 || ledgers.Select(row => row.Identity).Distinct().Count() != ledgers.Length)
            throw new InvalidOperationException("The invoice does not identify a bounded set of posting ledgers.");
        var query = BuildCollectionRequest("StockFlowRegularInvoiceLedgers", "Ledger", invoice.TallyCompanyName, "Name", "GUID");
        var filter = string.Join(" OR ", ledgers.Select(row => $"$GUID = \"{row.Identity}\""));
        var document = await RehearseInvoiceExchange(invoice, company, WithVoucherFilter(query, filter), exchange, ct, native: true);
        var rows = CollectionRows(document, "LEDGER", native: true);
        if (rows.Count != ledgers.Length)
            throw new InvalidOperationException("The provider did not return the exact posting ledgers.");
        foreach (var ledger in ledgers) RequireMaster(rows, ledger.Name, ledger.Identity, company);
    }

    private static bool LedgerMatches(XElement actual, XElement target) =>
        UniqueField(actual, "LEDGERNAME") == UniqueField(target, "LEDGERNAME")
        && Amount(actual, "AMOUNT") == Amount(target, "AMOUNT");

    private static bool InitialLedgerMatches(XElement actual, XElement target)
    {
        if (!LedgerMatches(actual, target)
            || ParseOptionalFlag(UniqueField(actual, "ISDEEMEDPOSITIVE")) != ParseOptionalFlag(UniqueField(target, "ISDEEMEDPOSITIVE"))
            || (ParseOptionalFlag(ObservationField(actual, "ISPARTYLEDGER")) == true)
                != (ParseOptionalFlag(ObservationField(target, "ISPARTYLEDGER")) == true))
            return false;
        RequireEntries(actual.Elements("BILLALLOCATIONS.LIST").Where(row => row.HasElements), target.Elements("BILLALLOCATIONS.LIST"),
            (row, expected) => UniqueField(row, "NAME") == UniqueField(expected, "NAME")
                && UniqueField(row, "BILLTYPE") == UniqueField(expected, "BILLTYPE")
                && Amount(row, "AMOUNT") == Amount(expected, "AMOUNT"));
        return true;
    }

    private static IEnumerable<XElement> InvoiceLedgerEntries(XElement voucher, bool allowNativeMirror = false)
    {
        var entries = voucher.Elements().Where(row =>
            (row.Name.LocalName is "LEDGERENTRIES.LIST" or "ALLLEDGERENTRIES.LIST") && row.HasElements);
        if (!allowNativeMirror)
            return entries;

        // The installed ledger-only export returns the same postings under both collection names.
        var ledgers = voucher.Elements("LEDGERENTRIES.LIST").Where(row => row.HasElements).ToArray();
        var allLedgers = voucher.Elements("ALLLEDGERENTRIES.LIST").Where(row => row.HasElements).ToArray();
        if (ledgers.Length == 0 || allLedgers.Length == 0)
            return entries;
        if (ledgers.Length != allLedgers.Length || !ledgers.Zip(allLedgers).All(pair =>
            XNode.DeepEquals(pair.First, new XElement(pair.First.Name, pair.Second.Attributes(), pair.Second.Nodes()))))
            throw new InvalidOperationException("The installed ledger collections disagree.");
        return ledgers;
    }

    private static bool MatchesApprovedMaster(string observed, string? approved, Guid company) =>
        MasterCaptureSync.NormalizeRecordIdentity(approved, company) is { } identity
        && MasterCaptureSync.NormalizeRecordIdentity(observed, company) == identity;

    internal static string ApprovedRoundOffIdentity(OutboundInvoice invoice, JsonElement approved, Guid company)
    {
        var ledgers = approved.GetProperty("approval_facts").GetProperty("ledgers").EnumerateArray()
            .Where(row => string.Equals(row.GetProperty("name").GetString(), invoice.RoundOff!.Ledger, StringComparison.OrdinalIgnoreCase))
            .ToArray();
        return ledgers is [var ledger] && ledger.GetProperty("name").GetString() == invoice.RoundOff!.Ledger
            && MasterCaptureSync.NormalizeRecordIdentity(ledger.GetProperty("guid").GetString(), company) is { } identity
            ? identity
            : throw new InvalidOperationException("The approved round-off ledger lacks a unique Tally identity.");
    }

    private static async Task CheckInstalledStockIdentities(OutboundInvoice invoice, JsonElement[] lines, Guid company,
        Func<string, CancellationToken, Task<XDocument>> exchange, CancellationToken ct)
    {
        var stocks = lines.Select(line => (Name: line.GetProperty("tally_stock_item_name").GetString(),
            Identity: MasterCaptureSync.NormalizeRecordIdentity(line.GetProperty("verified_tally_stock_identity").GetString(), company)))
            .Distinct().ToArray();
        if (stocks.Length == 0 || stocks.Any(stock => stock.Identity is null))
            throw new InvalidOperationException("The approved inventory lacks a company-scoped identity.");
        var query = BuildCollectionRequest("StockFlowInvoiceStockIdentities", "StockItem", invoice.TallyCompanyName, "Name", "GUID");
        var filter = string.Join(" OR ", stocks.Select(stock => $"$GUID = \"{stock.Identity}\""));
        var response = await RehearseInvoiceExchange(invoice, company, WithVoucherFilter(query, filter), exchange, ct, native: true);
        var rows = CollectionRows(response, "STOCKITEM", native: true);
        if (rows.Count != stocks.Length)
            throw new InvalidOperationException("The installed inventory identities are ambiguous or incomplete.");
        foreach (var stock in stocks) RequireMaster(rows, stock.Name, stock.Identity, company);
    }

    internal static string? VerifyInstalledItemLedgers(XElement actual, XElement expected,
        bool allowProviderOnAccount = false, bool allowAccountantNewRefs = false, bool ledgerOnly = false)
    {
        var direct = expected.Elements("LEDGERENTRIES.LIST").ToArray();
        var primary = ledgerOnly ? InvoiceLedgerEntries(actual, allowNativeMirror: true).ToArray()
            : actual.Elements("LEDGERENTRIES.LIST").Where(row => row.HasElements).ToArray();
        var aggregate = ledgerOnly ? [] : actual.Elements("ALLLEDGERENTRIES.LIST").Where(row => row.HasElements).ToArray();
        string? providerOnAccountAmount = null;
        if (allowProviderOnAccount || allowAccountantNewRefs)
        {
            var partyIndex = Array.FindIndex(direct, row => ObservationField(row, "ISPARTYLEDGER") == "Yes"
                && !row.Elements("BILLALLOCATIONS.LIST").Any());
            if (partyIndex >= 0)
            {
                var party = direct[partyIndex];
                var bills = ObservedPartyBills(primary, party);
                if (bills.Length != 0)
                {
                    var amount = Amount(party, "AMOUNT");
                    if (allowProviderOnAccount)
                    {
                        if (bills is not [var bill] || UniqueField(bill, "NAME").Length != 0
                            || UniqueField(bill, "BILLTYPE") != "On Account" || Amount(bill, "AMOUNT") != amount
                            || bill.Elements().Any(field => !string.IsNullOrWhiteSpace(field.Value) &&
                                (field.Name.LocalName, field.Value.Trim()) is not (("TDSDEDUCTEEISSPECIALRATE", "No")
                                    or ("TDSDEDUCTEESPECIALRATE", "0"))
                                && field.Name.LocalName is not ("BILLTYPE" or "AMOUNT")))
                            throw new InvalidOperationException("Tally returned a bill allocation other than its verified full On Account default.");
                        providerOnAccountAmount = amount.ToString("0.00", CultureInfo.InvariantCulture);
                    }
                    else if (bills.Any(bill => UniqueField(bill, "BILLTYPE") != "New Ref" || Amount(bill, "AMOUNT") >= 0)
                        || bills.Sum(bill => Amount(bill, "AMOUNT")) != amount
                        || bills.Select(bill => UniqueField(bill, "NAME")).Where(name => name.Length != 0)
                            .Distinct(StringComparer.Ordinal).Count() != bills.Length)
                        throw new InvalidOperationException("The accountant's bill references do not reconcile to the posted invoice.");
                    if (aggregate.Length != 0 && !bills.SequenceEqual(ObservedPartyBills(aggregate, party), XNode.EqualityComparer))
                        throw new InvalidOperationException("The installed bill allocation collections disagree.");
                    direct[partyIndex] = new XElement(party);
                    direct[partyIndex].Add(bills);
                }
            }
        }
        RequireEntries(primary, direct, InitialLedgerMatches);
        foreach (var entry in direct.Where(row => row.Element("METHODTYPE") is not null))
        {
            var actualEntry = primary.Single(row => LedgerMatches(row, entry));
            if (new[] { "METHODTYPE", "LEDGERFROMITEM", "REMOVEZEROENTRIES" }
                    .Any(field => UniqueField(actualEntry, field) != UniqueField(entry, field))
                || (entry.Element("ROUNDLIMIT") is not null &&
                    (UniqueField(actualEntry, "ROUNDTYPE") != UniqueField(entry, "ROUNDTYPE")
                        || Amount(actualEntry, "ROUNDLIMIT") != Amount(entry, "ROUNDLIMIT"))))
                throw new InvalidOperationException("Tally did not retain the approved native GST or round-off calculation.");
        }
        if (aggregate.Length == 0) return providerOnAccountAmount;
        var stockSales = expected.Descendants("ACCOUNTINGALLOCATIONS.LIST")
            .GroupBy(row => UniqueField(row, "LEDGERNAME"))
            .Select(rows => new XElement("LEDGERENTRIES.LIST",
                new XElement("LEDGERNAME", rows.Key),
                new XElement("AMOUNT", rows.Sum(row => Amount(row, "AMOUNT"))),
                new XElement("ISDEEMEDPOSITIVE", "No")))
            .ToArray();
        if (stockSales.Any(sale => direct.Any(row => UniqueField(row, "LEDGERNAME") == UniqueField(sale, "LEDGERNAME"))))
            throw new InvalidOperationException("The aggregate Sales and direct posting ledgers overlap.");
        RequireEntries(aggregate, direct.Concat(stockSales), InitialLedgerMatches);
        return providerOnAccountAmount;
    }

    private static XElement[] ObservedPartyBills(XElement[] postings, XElement party) =>
        postings.Where(row => LedgerMatches(row, party) && ObservationField(row, "ISPARTYLEDGER") == "Yes")
            .SelectMany(row => row.Elements("BILLALLOCATIONS.LIST")).Where(row => row.HasElements).ToArray();

    internal static void CompareInvoiceInventory(XElement voucher, XElement expected, JsonElement[] lines, Guid company,
        bool nativeGstItem = false, string gstTreatment = "", string? nilRateLedger = null)
    {
        var inventory = voucher.Elements().Where(row => (row.Name.LocalName is "ALLINVENTORYENTRIES.LIST" or "INVENTORYENTRIES.LIST") && row.HasElements).ToList();
        var targets = expected.Elements("ALLINVENTORYENTRIES.LIST").ToArray();
        if (inventory.Count != targets.Length)
            throw new InvalidOperationException("Readback has an unexpected stock effect or missing inventory lines.");
        for (var index = 0; index < targets.Length; index++)
        {
            var target = targets[index];
            var line = lines[index];
            var match = inventory.FindIndex(row =>
                UniqueField(row, "STOCKITEMNAME") == UniqueField(target, "STOCKITEMNAME")
                && (nativeGstItem && row.Elements("STOCKITEMGUID").Count() <= 1 &&
                    string.IsNullOrEmpty(ObservationField(row, "STOCKITEMGUID"))
                    || MatchesApprovedMaster(UniqueField(row, "STOCKITEMGUID"), line.GetProperty("verified_tally_stock_identity").GetString(), company))
                && Measure(UniqueField(row, "ACTUALQTY"), ' ') == Measure(UniqueField(target, "ACTUALQTY"), ' ')
                && Measure(UniqueField(row, "BILLEDQTY"), ' ') == Measure(UniqueField(target, "BILLEDQTY"), ' ')
                && Measure(UniqueField(row, "RATE"), '/') == Measure(UniqueField(target, "RATE"), '/')
                && Amount(row, "AMOUNT") == Amount(target, "AMOUNT")
                && (target.Element("GSTHSNNAME") is null || UniqueField(row, "GSTHSNNAME") == UniqueField(target, "GSTHSNNAME"))
                && (nilRateLedger is not null ? MatchesLedgerNilRate(row, nilRateLedger, line.GetProperty("hsn").GetString())
                    : nativeGstItem ? InstalledInvoiceLineTaxMatches(row, line, gstTreatment) :
                    line.GetProperty("gst_rate").ValueKind == JsonValueKind.Null ||
                    Amount(row, "GSTRATE") == ReadAmount(line.GetProperty("gst_rate").GetString() ?? "")));
            if (match < 0)
                throw new InvalidOperationException("Readback stock identity, quantity, rate, HSN, unit or GST differs.");
            RequireEntries(inventory[match].Elements("ACCOUNTINGALLOCATIONS.LIST").Where(row => row.HasElements),
                target.Elements("ACCOUNTINGALLOCATIONS.LIST"), (actual, expectedAllocation) =>
                    LedgerMatches(actual, expectedAllocation) && (expectedAllocation.Element("CLASSRATE") is null ||
                        Amount(actual, "CLASSRATE") == Amount(expectedAllocation, "CLASSRATE")));
            if (nativeGstItem)
                CompareInstalledBatches(inventory[match], target);
            inventory.RemoveAt(match);
        }
    }

    private static bool InstalledItemTaxRatesMatch(XElement row, JsonElement line)
    {
        var rates = row.Elements("RATEDETAILS.LIST").Where(entry => entry.HasElements).ToArray();
        var expected = new[] { ("CGST", "cgst_rate"), ("SGST/UTGST", "sgst_rate"), ("IGST", "igst_rate"),
            ("Cess", "cess_rate"), ("State Cess", "state_cess_rate") };
        if (rates.Length != expected.Length) return false;
        foreach (var (head, field) in expected)
        {
            var detail = rates.SingleOrDefault(entry => UniqueField(entry, "GSTRATEDUTYHEAD") == head);
            if (detail is null || !line.TryGetProperty(field, out var approved) || approved.ValueKind != JsonValueKind.String
                || Amount(detail, "GSTRATE") != ReadAmount(approved.GetString()!))
                return false;
        }
        return true;
    }

    private static bool HasOnlyZeroGstRates(XElement row) => row.Descendants().Where(field =>
        (field.Name.LocalName is "GSTRATE" or "GSTRATEPERUNIT") && !string.IsNullOrWhiteSpace(field.Value))
        .All(field => ReadAmount(field.Value.Trim()) == 0m);

    private static bool UsesLedgerNilRate(JsonElement approved) =>
        approved.TryGetProperty("installed_gst_item_invoice", out var pilot)
        && pilot.TryGetProperty("nil_rate_source", out var rateSource)
        && rateSource.GetString() == "SALES_LEDGER";

    internal static bool MatchesLedgerNilRate(XElement line, string ledger, string? hsn)
    {
        if (string.IsNullOrWhiteSpace(hsn)) return false;
        (string Field, string? Value)[] sources =
        [
            ("GSTOVRDNTAXABILITY", "Nil Rated"), ("GSTOVRDNTYPEOFSUPPLY", "Goods"),
            ("GSTSOURCETYPE", "Ledger"), ("GSTLEDGERSOURCE", ledger),
            ("HSNSOURCETYPE", "Stock Item"), ("HSNITEMSOURCE", ObservationField(line, "STOCKITEMNAME")),
            ("GSTHSNNAME", hsn), ("GSTOVRDNSTOREDNATURE", "System Inferred"),
            ("GSTRATEINFERAPPLICABILITY", "As per Masters/Company"),
            ("GSTHSNINFERAPPLICABILITY", "As per Masters/Company"),
        ];
        var allocations = line.Elements("ACCOUNTINGALLOCATIONS.LIST").Where(row => row.HasElements).ToArray();
        return sources.All(source => !string.IsNullOrWhiteSpace(source.Value) &&
                ObservationField(line, source.Field)?.TrimStart('\u0004').Trim() == source.Value)
            && allocations is [var allocation] && ObservationField(allocation, "LEDGERNAME") == ledger
            && new[] { "TEMPGSTCGSTRATE", "TEMPGSTSGSTRATE", "TEMPGSTIGSTRATE",
                "TEMPGSTSTATECESSRATE", "TEMPGSTCESSRATE", "TEMPGSTCESSQTYRATE" }
                .All(field => decimal.TryParse(ObservationField(line, field), NumberStyles.Number,
                    CultureInfo.InvariantCulture, out var rate) && rate == 0m)
            && HasOnlyZeroGstRates(line);
    }

    private static bool InstalledInvoiceLineTaxMatches(XElement row, JsonElement line, string treatment)
    {
        if (treatment is not ("NON_GST" or "NIL" or "EXEMPT")) return InstalledItemTaxRatesMatch(row, line);
        var taxability = DirectValue(row, "TAXABILITY");
        return HasOnlyZeroGstRates(row) && (treatment switch {
            "NIL" => taxability is "" or "Nil Rated",
            "EXEMPT" => taxability is "" or "Exempt",
            _ => taxability is "" or "Non GST" or "Non-GST" or "Not Applicable",
        });
    }

    private static void CompareInstalledBatches(XElement actual, XElement target) =>
        RequireEntries(actual.Elements("BATCHALLOCATIONS.LIST").Where(row => row.HasElements),
            target.Elements("BATCHALLOCATIONS.LIST"), (row, expected) =>
                new[] { "GODOWNNAME", "BATCHNAME", "TRACKINGNUMBER" }.All(field => UniqueField(row, field) == UniqueField(expected, field))
                && Amount(row, "AMOUNT") == Amount(expected, "AMOUNT")
                && Measure(UniqueField(row, "ACTUALQTY"), ' ') == Measure(UniqueField(expected, "ACTUALQTY"), ' ')
                && Measure(UniqueField(row, "BILLEDQTY"), ' ') == Measure(UniqueField(expected, "BILLEDQTY"), ' '));

    private static (decimal, string) Measure(string value, char separator)
    {
        var parts = value.Split(separator, 2, StringSplitOptions.TrimEntries);
        if (parts.Length != 2 || parts[1].Length == 0)
            throw new InvalidOperationException("Readback lacks the approved unit.");
        return (ReadAmount(parts[0]), parts[1]);
    }

    private static Dictionary<string, object?> ApprovedInvoiceAccounting(OutboundInvoice invoice, JsonElement approved)
    {
        var result = new Dictionary<string, object?>
        {
            ["reference"] = invoice.ExternalReference, ["invoice_date"] = invoice.InvoiceDate, ["voucher_type"] = invoice.VoucherType,
            ["ledger_name"] = invoice.LedgerName, ["ledger_guid"] = approved.GetProperty("approval_facts").GetProperty("ledger_guid"),
            ["representation"] = invoice.InvoiceRepresentation, ["sales_ledger"] = invoice.SalesLedger,
            ["subtotal"] = approved.GetProperty("subtotal"), ["tax"] = approved.GetProperty("tax"),
            ["discount"] = approved.GetProperty("discount"), ["total"] = approved.GetProperty("total"),
            ["lines"] = approved.GetProperty("grouped_lines").EnumerateArray().Select(line => SelectFields(line,
                "verified_tally_stock_identity", "tally_stock_item_name", "quantity_pieces", "rate", "amount",
                "hsn", "unit", "gst_rate", "sales_ledger")),
            ["tax_allocations"] = approved.GetProperty("tax_allocations").EnumerateArray().Select(tax => SelectFields(tax, "ledger", "rate", "amount")),
        };
        if (invoice.VoucherClass.Length != 0) result["voucher_class"] = invoice.VoucherClass;
        if (invoice.RoundOff is { } roundOff) result["round_off"] = new {
            ledger = roundOff.Ledger, amount = roundOff.Amount.ToString("0.00", CultureInfo.InvariantCulture),
        };
        return result;
    }

    internal static async Task<object> ObserveRehearsedInvoiceAsync(OutboundInvoice invoice, JsonElement approved,
        string expectedXml, Guid company, Guid voucherId, int masterId,
        Func<string, CancellationToken, Task<XDocument>> mockedExchange, CancellationToken ct, bool recovery = false)
    {
        var request = recovery
            ? BuildVoucherCollectionRequest(null, null, invoice.TallyCompanyName, masterId: masterId, observation: true,
                recoveryVoucher: voucherId, recoveryReference: invoice.ExternalReference)
            : BuildVoucherCollectionRequest(null, null, invoice.TallyCompanyName, observation: true);
        var response = await RehearseInvoiceExchange(invoice, company,
            request, mockedExchange, ct);
        var root = response.Root!;
        if (root.Elements("ERROR").Any() || root.Elements("LINEERROR").Any())
            throw new InvalidOperationException("The provider did not complete the observation exchange.");
        var complete = ParseOptionalFlag(ObservationField(root, "CAPTURECOMPLETE")) == true;
        var expected = XDocument.Parse(expectedXml).Descendants("VOUCHER").Single();
        int? Master(XElement row) => int.TryParse(ObservationField(row, "MASTERID"), NumberStyles.None,
            CultureInfo.InvariantCulture, out var value) ? value : null;
        var rows = CollectionRows(response, "VOUCHER");
        bool IsCandidate(XElement row) =>
            Guid.TryParse(ObservationField(row, "GUID"), out var identity) && identity == voucherId
            || Master(row) == masterId || row.Elements("REFERENCE").Any(field => field.Value.Trim() == invoice.ExternalReference);
        if (recovery && rows.Any(row => !IsCandidate(row)))
            throw new InvalidOperationException("The provider returned records outside the scoped recovery export.");
        var candidates = rows.Where(IsCandidate).Take(9).ToArray();
        return new {
            company_guid = company.ToString("D"), company_name = invoice.TallyCompanyName, complete,
            ambiguous = candidates.Length > 8,
            candidates = candidates.Take(8).Select(row => new {
                voucher_guid = ObservationField(row, "GUID"), master_id = Master(row),
                voucher_number = row.Elements("VOUCHERNUMBER").Any() ? ObservationField(row, "VOUCHERNUMBER") : "",
                optional = ParseOptionalFlag(ObservationField(row, "ISOPTIONAL")),
                cancelled = ParseOptionalFlag(ObservationField(row, "ISCANCELLED")),
                deleted = ParseOptionalFlag(ObservationField(row, "ISDELETED")),
                accounting = candidates.Length == 1 && Guid.TryParse(ObservationField(row, "GUID"), out var identity)
                    && identity == voucherId && Master(row) == masterId && ParseOptionalFlag(ObservationField(row, "ISCANCELLED")) == false
                    && ParseOptionalFlag(ObservationField(row, "ISDELETED")) == false
                    ? CompareObservedAccounting(invoice, approved, row, expected, company) : null,
            }).ToArray(),
        };
    }

    private static Dictionary<string, object?> CompareObservedAccounting(OutboundInvoice invoice, JsonElement approved,
        XElement voucher, XElement expected, Guid company)
    {
        var accounting = ApprovedInvoiceAccounting(invoice, approved);
        var facts = approved.GetProperty("approval_facts");
        var party = facts.GetProperty("tax_and_party");
        var partyLedger = facts.GetProperty("ledgers").EnumerateArray().Single(
            row => row.GetProperty("id").GetInt64() == facts.GetProperty("ledger_id").GetInt64());
        var groupGuid = StableGuid(partyLedger.GetProperty("group_guid").GetString() ?? "");
        var groupPath = partyLedger.GetProperty("group_path").GetString();
        var expectedClassification = party.EnumerateObject().ToDictionary(field => field.Name, field => field.Value.ToString());
        expectedClassification["group_guid"] = groupGuid.ToString("D");
        expectedClassification["group_path"] = groupPath ?? "";
        accounting["party_classification"] = expectedClassification;
        accounting["voucher_type_guid"] = StableGuid(facts.GetProperty("voucher").GetProperty("guid").GetString() ?? "").ToString("D");
        accounting["rounding"] = (invoice.RoundOff?.Amount ?? 0m).ToString("0.00", CultureInfo.InvariantCulture);
        if (invoice.InvoiceRepresentation == "ACCOUNTING") accounting["lines"] = Array.Empty<object>();

        foreach (var (key, field) in new[] { ("reference", "REFERENCE"), ("invoice_date", "DATE"),
            ("voucher_type", "VOUCHERTYPENAME"), ("ledger_name", "PARTYLEDGERNAME"), ("representation", "VCHENTRYMODE") })
        {
            var observed = ObservationField(voucher, field);
            var expectedValue = UniqueField(expected, field);
            if (observed != expectedValue && !(key == "invoice_date" && observed == invoice.InvoiceDate))
                accounting[key] = observed;
        }
        if (invoice.VoucherClass.Length != 0)
            accounting["voucher_class"] = ObservationField(voucher, "CLASSNAME");
        foreach (var (key, field, target) in new[] {
            ("ledger_guid", "PARTYLEDGERGUID", facts.GetProperty("ledger_guid").GetString()),
            ("voucher_type_guid", "VOUCHERTYPEGUID", (string?)accounting["voucher_type_guid"]),
        })
        {
            var observed = ObservationField(voucher, field);
            if (!Guid.TryParse(observed, out var parsed) || parsed == Guid.Empty || parsed != StableGuid(target ?? ""))
                accounting[key] = observed;
        }
        // The mock supplies explicit facts. The installed release still needs a proven classification export.
        var observedGroup = ObservationField(voucher, "PARTYGROUPGUID");
        var classification = party.EnumerateObject().ToDictionary(field => field.Name, field =>
            ObservationField(voucher, field.Name.ToUpperInvariant()));
        classification["group_guid"] = Guid.TryParse(observedGroup, out var parsedGroup) ? parsedGroup.ToString("D") : observedGroup;
        classification["group_path"] = ObservationField(voucher, "PARTYGROUPPATH");
        if (expectedClassification.Any(field => classification[field.Key] != field.Value))
            accounting["party_classification"] = classification;
        foreach (var key in new[] { "subtotal", "tax", "total", "discount", "rounding" })
        {
            var observed = ObservationField(voucher, key.ToUpperInvariant());
            if (key == "rounding" && invoice.RoundOff is not null && observed is null
                && !voucher.Elements("ROUNDING").Any()) continue;
            var expectedAmount = accounting[key] is JsonElement element ? element.GetString() : (string?)accounting[key];
            if (observed is null || !decimal.TryParse(observed, NumberStyles.AllowLeadingSign | NumberStyles.AllowDecimalPoint,
                    CultureInfo.InvariantCulture, out var value) || value != ReadAmount(expectedAmount ?? ""))
                accounting[key] = observed;
        }
        try
        {
            CompareInvoiceInventory(voucher, expected, approved.GetProperty("grouped_lines").EnumerateArray().ToArray(), company,
                gstTreatment: invoice.GstTreatment);
        }
        catch (InvalidOperationException)
        {
            accounting["lines"] = ObservedEntries(voucher, "ALLINVENTORYENTRIES.LIST", "INVENTORYENTRIES.LIST");
        }
        try
        {
            var rates = approved.GetProperty("tax_allocations").EnumerateArray().ToDictionary(
                row => row.GetProperty("ledger").GetString()!, row => ReadAmount(row.GetProperty("rate").GetString() ?? ""));
            RequireEntries(InvoiceLedgerEntries(voucher), expected.Elements("LEDGERENTRIES.LIST"), (actual, target) =>
                LedgerMatches(actual, target) && (!rates.TryGetValue(UniqueField(target, "LEDGERNAME"), out var rate)
                    || Amount(actual, "TAXRATE") == rate));
        }
        catch (InvalidOperationException)
        {
            accounting["tax_allocations"] = ObservedEntries(voucher, "ALLLEDGERENTRIES.LIST", "LEDGERENTRIES.LIST");
            accounting["posting_rows_unverified"] = true;
            if (invoice.RoundOff is not null) accounting["rounding"] = accounting["round_off"] = null;
        }
        var ledgers = facts.GetProperty("ledgers").EnumerateArray().ToDictionary(
            row => row.GetProperty("name").GetString()!, row => StableGuid(row.GetProperty("guid").GetString() ?? ""));
        var allocations = voucher.Descendants().Where(row => row.Name.LocalName is
            "ALLLEDGERENTRIES.LIST" or "LEDGERENTRIES.LIST" or "ACCOUNTINGALLOCATIONS.LIST").ToArray();
        if (allocations.Any(row => !ledgers.TryGetValue(ObservationField(row, "LEDGERNAME") ?? "", out var ledger)
                || !Guid.TryParse(ObservationField(row, "LEDGERGUID"), out var observed) || ledger != observed))
            accounting["sales_ledger"] = allocations.Select(row => new { name = ObservationField(row, "LEDGERNAME"),
                guid = ObservationField(row, "LEDGERGUID") }).ToArray();
        return accounting;
    }

    private static object[] ObservedEntries(XElement voucher, params string[] names) => voucher.Elements()
        .Where(row => names.Contains(row.Name.LocalName)).Select(row => (object)row.Descendants()
            .Where(field => !field.HasElements && field.Name.LocalName is "STOCKITEMNAME" or "STOCKITEMGUID" or "ACTUALQTY"
                or "BILLEDQTY" or "RATE" or "GSTHSNNAME" or "GSTRATE" or "LEDGERNAME" or "LEDGERGUID" or "AMOUNT" or "TAXRATE")
            .Select(field => new { field = field.Name.LocalName, value = field.Value }).ToArray()).ToArray();

    private static Dictionary<string, JsonElement> SelectFields(JsonElement record, params string[] keys) =>
        keys.ToDictionary(key => key, key => record.GetProperty(key));

    private static decimal Amount(XElement row, string field) => ReadAmount(UniqueField(row, field));

    private static decimal ReadAmount(string value) =>
        decimal.TryParse(value, NumberStyles.AllowLeadingSign | NumberStyles.AllowDecimalPoint, CultureInfo.InvariantCulture, out var amount)
            ? amount : throw new InvalidOperationException("The response lacks an exact monetary amount.");

    private static void RequireEntries(IEnumerable<XElement> actual, IEnumerable<XElement> expected,
        Func<XElement, XElement, bool> matches)
    {
        var remaining = actual.ToList();
        foreach (var target in expected)
        {
            var index = remaining.FindIndex(row => matches(row, target));
            if (index < 0) throw new InvalidOperationException("Readback ledger allocation differs from the approval.");
            remaining.RemoveAt(index);
        }
        if (remaining.Count != 0) throw new InvalidOperationException("Readback has unexpected ledger allocations.");
    }
}
