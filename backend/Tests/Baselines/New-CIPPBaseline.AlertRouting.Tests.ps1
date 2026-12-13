# Alert channels are stored on the rollout row as a clean comma list (blank keeps the original
# routing), and each standard's custom alert title is stored on its delta rows.

BeforeAll {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CippTable { param($tablename) @{ Context = "stub-$tablename" } }
    function ConvertTo-CIPPODataFilterValue { param($Value, $Type) "$Value" }
    function Get-CIPPAzDataTableEntity { param($Context, $Filter) }
    function Add-CIPPAzDataTableEntity { param($Context, $Entity) }
    function Remove-CIPPAzDataTableEntity { param($Context, $Entity, [switch]$Force) }
    function Get-TenantGroups { @() }
    function Get-Tenants { param($TenantFilter, [switch]$IncludeErrors) @() }

    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/Baselines/New-CIPPBaseline.ps1')
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/Get-CIPPTenantLookup.ps1')

    function Get-Payload {
        param($Channels, $Title)
        [pscustomobject]@{
            GUID            = 'baseline-1'
            templateName    = 'My Baseline'
            assignedTenants = @('AllTenants')
            alertChannels   = $Channels
            stages          = @([pscustomobject]@{ name = 'Stage 1'; standards = @([pscustomobject]@{ standard = 'PlainStd'; instance = 'PlainStd'; variables = @{}; alertTitle = $Title }) })
        }
    }
}

Describe 'New-CIPPBaseline alert routing and titles' {
    BeforeEach {
        $script:Written = [System.Collections.Generic.List[object]]::new()
        Mock -CommandName Get-CIPPAzDataTableEntity -MockWith { @() }
        Mock -CommandName Add-CIPPAzDataTableEntity -MockWith { param($Context, $Entity) $script:Written.Add($Entity) }
    }

    It 'stores no channels when none are chosen, keeping the original routing' {
        $null = New-CIPPBaseline -Baseline (Get-Payload $null $null) -User 'tester'

        $script:Written.Where({ $_.PartitionKey -eq 'rollout' })[0].alertChannels | Should -Be ''
    }

    It 'stores known channels once, lower-cased, and drops anything else' {
        $null = New-CIPPBaseline -Baseline (Get-Payload @('Email', 'webhook', 'email', 'sms') $null) -User 'tester'

        $script:Written.Where({ $_.PartitionKey -eq 'rollout' })[0].alertChannels | Should -Be 'email,webhook'
    }

    It 'accepts the comma list a stored row carries' {
        $null = New-CIPPBaseline -Baseline (Get-Payload 'psa,email' $null) -User 'tester'

        $script:Written.Where({ $_.PartitionKey -eq 'rollout' })[0].alertChannels | Should -Be 'psa,email'
    }

    It 'stores the trimmed alert title on the standard delta row' {
        $null = New-CIPPBaseline -Baseline (Get-Payload $null '  Enterprise apps not used in 365 days ') -User 'tester'

        $script:Written.Where({ $_.PartitionKey -eq 'standardItem' })[0].alertTitle | Should -Be 'Enterprise apps not used in 365 days'
    }
}
