XL Apparals Tally Connector - Office Setup 1.0.69

This folder contains the signed Setup.exe and its embedded MSI, the public
publisher certificate, and SHA256SUMS.txt. Do not distribute any private key.

1. Open PowerShell in this folder and verify both files:

   (Get-FileHash .\XL-Apparals-Tally-Connector-Office-Setup.exe -Algorithm SHA256).Hash
   (Get-FileHash .\XL-Apparals-Office-Publisher.cer -Algorithm SHA256).Hash

   Expected Setup.exe SHA-256:
   38A8C08160B1478B05ABD5BC6ADF3D178B9FB39CACA63C2ACAA318AF5BB4E6D1

   Expected public certificate file SHA-256:
   2DD992E6219479B557D7E05B996F509EB0D418F160CAE7D17A342AFD07163A18

2. Verify and trust only the public certificate for the current office account:

   $cer = (Resolve-Path .\XL-Apparals-Office-Publisher.cer).Path
   $cert = [Security.Cryptography.X509Certificates.X509Certificate2]::new($cer)
   if ($cert.HasPrivateKey -or $cert.Thumbprint -ne 'CC1314EA72B4A2403AFCF112EF52876D6E75F284' -or
       (Get-FileHash -LiteralPath $cer -Algorithm SHA256).Hash -ne '2DD992E6219479B557D7E05B996F509EB0D418F160CAE7D17A342AFD07163A18') {
       throw 'Office publisher certificate identity mismatch.'
   }
   Import-Certificate -FilePath $cer -CertStoreLocation 'Cert:\CurrentUser\TrustedPeople'

3. Verify the installer signature:

   $sig = Get-AuthenticodeSignature .\XL-Apparals-Tally-Connector-Office-Setup.exe
   if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Thumbprint -ne 'CC1314EA72B4A2403AFCF112EF52876D6E75F284') {
       throw 'Setup.exe signature verification failed.'
   }

4. Run Setup.exe as administrator and follow the installer. Do not uninstall the
   existing connector first. Preserve existing profile data and receipts.

5. Office installation, verifier, restart, and synchronization acceptance are
   operator tasks. Do not launch the connector or synchronize with production
   until production access is separately authorized.
