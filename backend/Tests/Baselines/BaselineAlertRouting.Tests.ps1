# Per-baseline alert routing (issue #1488) and per-item alert titles (issue #1489): the work
# items carry the baseline's channels and the item's title so the queued alert row has them.

BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Write-LogMessage { param($API, $tenant, $message, $Sev, $LogData) }
    function Get-TenantGroups { @() }
    function Get-Tenants { param($TenantFilter, [switch]$IncludeErrors) @() }
    function Get-CippTable { param($tablename) @{} }
    function ConvertTo-CIPPODataFilterValue { param($Value, $Type) "$Value" -replace "'", "''" }
    function Get-CIPPAzDataTableEntity { param($Filter) @() }
    function Get-CIPPBaseline { $script:Baselines }
    function Get-CIPPBaselineDefinition { $script:Definitions }
    function Expand-CIPPBaselineTemplatePackage { param($Definition, $Config, $TemplateRows) @() }

    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Baselines/Get-CIPPBaselineWorkItems.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Get-CIPPTenantLookup.ps1')

    $script:Definitions = @(
        [PSCustomObject]@{ name = 'PlainStd'; label = 'Plain Standard'; variables = [PSCustomObject]@{ value = [PSCustomObject]@{ type = 'number'; label = 'Value' } } }
    )
    $script:NewBaseline = {
        param($Guid, $Channels, $Title)
        [PSCustomObject]@{
            GUID                 = $Guid
            templateName         = "Baseline $Guid"
            assignments          = @([PSCustomObject]@{ value = 'AllTenants' })
            excludedTenants      = @()
            alertEmails          = ''
            alertWebhookUrl      = ''
            alertChannels        = @($Channels)
            disableAlerts        = $false
            disableScheduledRuns = $false
            updatedAt            = 100
            stages               = @([PSCustomObject]@{ name = 'Stage 1'; standardsConfig = @([PSCustomObject]@{
                            standard = 'PlainStd'; instance = 'PlainStd'; variables = [PSCustomObject]@{ value = 1 }
                            remediateEnabled = $false; alertEnabled = $true; alertOnRemediate = $false; alertTitle = $Title
                        })
                })
            tenantStates         = @([PSCustomObject]@{ tenantFilter = 'northwind.example'; tenantName = 'Northwind'; currentStage = 1 })
        }
    }
}

Describe 'Baseline work items carry alert routing and title' {
    It 'copies the baseline channels and the item title onto the work item' {
        $script:Baselines = @(& $script:NewBaseline 'a' @('email', 'webhook') 'Enterprise apps not used in 365 days')

        $Item = @(Get-CIPPBaselineWorkItems)[0]

        @($Item.AlertChannels) | Should -Be @('email', 'webhook')
        $Item.AlertTitle | Should -Be 'Enterprise apps not used in 365 days'
    }

    It 'leaves channels and title empty when neither is set' {
        $script:Baselines = @(& $script:NewBaseline 'a' @() $null)

        $Item = @(Get-CIPPBaselineWorkItems)[0]

        @($Item.AlertChannels).Where({ $_ }).Count | Should -Be 0
        $Item.AlertTitle | Should -BeNullOrEmpty
    }

    It 'keeps a title from either twin when two baselines configure the same standard identically' {
        $script:Baselines = @(
            (& $script:NewBaseline 'a' @() $null)
            (& $script:NewBaseline 'b' @() 'Custom title')
        )

        $Items = @(Get-CIPPBaselineWorkItems)

        $Items.Count | Should -Be 1
        $Items[0].AlertTitle | Should -Be 'Custom title'
    }
}
