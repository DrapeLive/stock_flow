$d = Get-OdbcDsn | Where-Object { $_.Name -eq 'TallyODBC64_9000' }
$d | Format-List *
Write-Output "Attributes:"
$d.Attributes | ForEach-Object { Write-Output "$($_.Key) = $($_.Value)" }