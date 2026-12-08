# Draft for Tally developer support

**Subject** · Supported read-only identity coverage, deletion and continuity in TallyPrime 7.1

StockFlow integrates with TallyPrime Series A 7.1.0 Build 29327 using loopback XML. We need to verify all voucher identities in a source window before applying native changes. The tested installation was reported to be in Educational Mode.

In two date-scope controls we sent an XML Export request with TYPE=Data, ID=DayBook, the selected company in SVCURRENTCOMPANY, and the same typed date in SVFROMDATE and SVTODATE. Requests for 12 April 2026 and 29 April 2026 each returned the same voucher dated 1 November 2026. Independently exported Day Books contain one distinct voucher on each requested date. In a four-voucher synthetic company, a known-empty April interval returned the April 1 rows and a May interval omitted its known sale. The separately queried native collection matched the four saved identity headers.

We have prepared a request-local variation with report-level dates and a local filter on Day Book's default collection. It requests voucher identity and status fields. A separate two-GUID metadata control uses Include Deleted and IsDeleted against a known archived deletion and a distinct cancellation. These requests await installed execution. Earlier ordinary voucher reads showed the archived deleted identity disappearing without an event.

1. Which supported report, report context or API enumerates exact voucher GUIDs and MasterIDs across accounting dates, including optional, cancelled and non-posting vouchers? How can clients read its effective dates and verify a complete terminal identity set independently of a native Voucher collection?
2. Can a request-local date assignment and filter repair the underlying Day Book enumeration on this build? Which supported report or line context can project GUID, MasterID, AlterID, voucher date, type and status with a bounded response?
3. On which releases, licence modes and company settings does Include Deleted retain a queryable original GUID and MasterID? Does deletion have an ordered revision, and how does backup, restore or rewrite affect retention? We seek supported object-identity and state metadata.
4. Does XML or TDL expose an immutable snapshot, change cutoff, or generation value that changes on same-GUID restore? Can a concurrent traversal compare the same ordered marker and identity sequence across pages?
5. Is there a supported bounded per-ledger outstanding report that includes both signed sides, on-account credits, explicitly empty ledgers, and pending bills with due-date semantics at a specified date?

The company and voucher identities, customer names and monetary data have been omitted. Additional synthetic request and response material can be supplied after approval.
