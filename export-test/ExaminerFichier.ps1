$fichier = 'D:\_SQL\QueryAuditToolForMSSql\export-test\FullAudit_._SQL2K19_20261120T204819215Z_d3b9eaf2db8f4e9982b5d3927b5c0357.jsonl'

Get-Content -LiteralPath $fichier -TotalCount 5
Pour les rendre plus lisibles :
Get-Content -LiteralPath $fichier -TotalCount 5 |
    ForEach-Object {
        $_ | ConvertFrom-Json | Format-List *
    }
    