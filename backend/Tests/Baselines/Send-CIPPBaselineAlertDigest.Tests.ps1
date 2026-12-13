# Pester tests for Send-CIPPBaselineAlertDigest: every finished baseline orchestration runs the digest, so
# concurrent callers must each send only the queued rows they managed to delete (issue #1159).

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $FunctionPath = Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter 'Send-CIPPBaselineAlertDigest.ps1' -File |
        Select-Object -First 1 -ExpandProperty FullName

    function Get-CippTable { param($TableName) @{ Context = $TableName } }
    function Get-CIPPAzDataTableEntity { param($Context, $Filter) }
    function Remove-AzDataTableEntity { param($Context, $Entity, [switch]$Force) }
    function New-CIPPAlertTemplate { param($Format, $InputObject, $Data, $CIPPURL, $Tenant) @{ title = 'title'; htmlcontent = 'html' } }
    function Send-CIPPAlert { param($Type, $Title, $HTMLContent, $JSONContent, $TenantFilter, $altEmail, $altWebhook, $APIName, $SchemaSource, $InvokingCommand, [switch]$UseStandardizedSchema) }
    function Write-LogMessage { param($API, $tenant, $message, $Sev) }

    . $FunctionPath
}

Describe 'Send-CIPPBaselineAlertDigest' {
    BeforeEach {
        $Queued = @(
            [pscustomobject]@{ PartitionKey = 'contoso.com'; RowKey = 'ManualTask~a-Drift'; Event = 'Drift'; Standard = 'ManualTask#a'; Differences = '[]'; Timestamp = [datetime]::UtcNow }
            [pscustomobject]@{ PartitionKey = 'contoso.com'; RowKey = 'ManualTask~b-Drift'; Event = 'Drift'; Standard = 'ManualTask#b'; Differences = '[]'; Timestamp = [datetime]::UtcNow }
        )
        $Notifications = [pscustomobject]@{ sendtoIntegration = $false }
        Mock Get-CIPPAzDataTableEntity {
            if ($Context -eq 'BaselineAlertQueue') { $Queued }
            if ($Context -eq 'SchedulerConfig') { $Notifications }
        }
        Mock Remove-AzDataTableEntity { }
        Mock New-CIPPAlertTemplate { @{ title = 'title'; htmlcontent = 'html' } }
        Mock Send-CIPPAlert { }
        Mock Write-LogMessage { }
    }

    It 'sends every row it claims, once per channel' {
        Send-CIPPBaselineAlertDigest

        Should -Invoke Send-CIPPAlert -Times 2 -Exactly
        Should -Invoke New-CIPPAlertTemplate -Times 1 -Exactly -ParameterFilter { @($Data).Count -eq 2 }
    }

    It 'skips rows another digest already deleted' {
        Mock Remove-AzDataTableEntity { if ($Entity.RowKey -eq 'ManualTask~a-Drift') { throw 'ResourceNotFound' } }

        Send-CIPPBaselineAlertDigest

        Should -Invoke New-CIPPAlertTemplate -Times 1 -Exactly -ParameterFilter { @($Data).Count -eq 1 -and $Data[0].Standard -eq 'ManualTask#b' }
    }

    It 'sends nothing when every row was claimed elsewhere' {
        Mock Remove-AzDataTableEntity { throw 'ResourceNotFound' }

        Send-CIPPBaselineAlertDigest

        Should -Invoke Send-CIPPAlert -Times 0 -Exactly
    }

    It 'deletes with the ETag check, so a row re-queued after the read is left for the next digest' {
        Send-CIPPBaselineAlertDigest

        Should -Invoke Remove-AzDataTableEntity -Times 0 -Exactly -ParameterFilter { $Force }
    }
}

Describe 'Send-CIPPBaselineAlertDigest routing (issue #1488)' {
    BeforeEach {
        $Notifications = [pscustomobject]@{ sendtoIntegration = $true }
        $NewRow = {
            param($Standard, [hashtable]$Extra)
            $Row = [ordered]@{ PartitionKey = 'northwind.example'; RowKey = "$Standard-Drift"; Event = 'Drift'; Standard = $Standard; Label = $Standard; Differences = '[]'; Timestamp = [datetime]::UtcNow }
            foreach ($Key in $Extra.Keys) { $Row[$Key] = $Extra[$Key] }
            [pscustomobject]$Row
        }
        Mock Get-CIPPAzDataTableEntity {
            if ($Context -eq 'BaselineAlertQueue') { $Queued }
            if ($Context -eq 'SchedulerConfig') { $Notifications }
        }
        Mock Remove-AzDataTableEntity { }
        Mock New-CIPPAlertTemplate { @{ title = 'title'; htmlcontent = 'html' } }
        Mock Send-CIPPAlert { }
        Mock Write-LogMessage { }
    }

    It 'sends email, webhook and a PSA ticket when the baseline has no channels or destinations' {
        $Queued = @(& $NewRow 'A' @{})

        Send-CIPPBaselineAlertDigest

        Should -Invoke Send-CIPPAlert -Times 1 -Exactly -ParameterFilter { $Type -eq 'email' -and -not $altEmail }
        Should -Invoke Send-CIPPAlert -Times 1 -Exactly -ParameterFilter { $Type -eq 'webhook' -and -not $altWebhook }
        Should -Invoke Send-CIPPAlert -Times 1 -Exactly -ParameterFilter { $Type -eq 'psa' }
    }

    It 'keeps the original override routing when no channels are chosen: own email only, no PSA' {
        $Queued = @(& $NewRow 'A' @{ AlertEmails = 'alerts@northwind.example' })

        Send-CIPPBaselineAlertDigest

        Should -Invoke Send-CIPPAlert -Times 1 -Exactly -ParameterFilter { $Type -eq 'email' -and $altEmail -eq 'alerts@northwind.example' }
        Should -Invoke Send-CIPPAlert -Times 0 -Exactly -ParameterFilter { $Type -in @('webhook', 'psa') }
    }

    It 'skips the PSA when the channels leave it out' {
        $Queued = @(& $NewRow 'A' @{ AlertChannels = 'email,webhook' })

        Send-CIPPBaselineAlertDigest

        Should -Invoke Send-CIPPAlert -Times 1 -Exactly -ParameterFilter { $Type -eq 'email' }
        Should -Invoke Send-CIPPAlert -Times 1 -Exactly -ParameterFilter { $Type -eq 'webhook' }
        Should -Invoke Send-CIPPAlert -Times 0 -Exactly -ParameterFilter { $Type -eq 'psa' }
    }

    It 'sends only a PSA ticket when that is the only channel' {
        $Queued = @(& $NewRow 'A' @{ AlertChannels = 'psa' })

        Send-CIPPBaselineAlertDigest

        Should -Invoke Send-CIPPAlert -Times 1 -Exactly -ParameterFilter { $Type -eq 'psa' }
        Should -Invoke Send-CIPPAlert -Times 0 -Exactly -ParameterFilter { $Type -in @('email', 'webhook') }
    }

    It 'still needs the PSA integration switched on in notification settings' {
        $Notifications = [pscustomobject]@{ sendtoIntegration = $false }
        $Queued = @(& $NewRow 'A' @{ AlertChannels = 'psa' })

        Send-CIPPBaselineAlertDigest

        Should -Invoke Send-CIPPAlert -Times 0 -Exactly
    }

    It 'sends a chosen channel to the baseline destination when one is set, alongside the PSA' {
        $Queued = @(& $NewRow 'A' @{ AlertChannels = 'email,psa'; AlertEmails = 'alerts@northwind.example'; AlertWebhookUrl = 'https://hooks.example/a' })

        Send-CIPPBaselineAlertDigest

        Should -Invoke Send-CIPPAlert -Times 1 -Exactly -ParameterFilter { $Type -eq 'email' -and $altEmail -eq 'alerts@northwind.example' }
        Should -Invoke Send-CIPPAlert -Times 1 -Exactly -ParameterFilter { $Type -eq 'psa' }
        Should -Invoke Send-CIPPAlert -Times 0 -Exactly -ParameterFilter { $Type -eq 'webhook' }
    }

    It 'gives an item with a custom title its own alert and keeps the rest together' {
        $Queued = @(
            (& $NewRow 'A' @{})
            (& $NewRow 'B' @{})
            (& $NewRow 'C' @{ AlertTitle = 'Enterprise apps not used in 365 days' })
        )

        Send-CIPPBaselineAlertDigest

        Should -Invoke New-CIPPAlertTemplate -Times 1 -Exactly -ParameterFilter { $Format -eq 'html' -and @($Data).Count -eq 2 }
        Should -Invoke New-CIPPAlertTemplate -Times 1 -Exactly -ParameterFilter { $Format -eq 'html' -and @($Data).Count -eq 1 -and $Data[0].AlertTitle -eq 'Enterprise apps not used in 365 days' }
    }

    It 'puts the custom title in the webhook payload' {
        $Queued = @(& $NewRow 'A' @{ AlertTitle = 'Custom' })

        Send-CIPPBaselineAlertDigest

        Should -Invoke Send-CIPPAlert -Times 1 -Exactly -ParameterFilter { $Type -eq 'webhook' -and ($JSONContent | ConvertFrom-Json).Standards[0].AlertTitle -eq 'Custom' }
    }
}
