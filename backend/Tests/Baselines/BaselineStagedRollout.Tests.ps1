# Staged baseline rollout (issue #1468): a pending revision runs on the pilot tenants while every
# other assigned tenant keeps the approved revision, and promotion goes through New-CIPPBaseline.

BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CippTable { param($tablename) @{ Context = "stub-$tablename" } }
    function Get-CIPPAzDataTableEntity { param($Context, $Filter) }
    function Add-CIPPAzDataTableEntity { param($Context, $Entity, [switch]$Force) }
    function Remove-CIPPAzDataTableEntity { param($Context, $Entity, [switch]$Force) }
    function ConvertTo-CIPPODataFilterValue { param($Value, $Type) "$Value" }
    function Get-Tenants { param([switch]$IncludeErrors) $script:Tenants }
    function Get-TenantGroups { $script:Groups }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function Get-CIPPBaselineDefinition { param($Name) @() }
    function Expand-CIPPBaselineTemplatePackage { param($Definition, $Config, $TemplateRows) @() }
    function Get-CIPPTemplateSourceUrl { param($Source, $SourcePath, $Repos) }
    function New-CIPPBaseline { param($Baseline, $User, $Source, $SHA, $SourcePath, [bool]$LocalChanges, $Managed, $Revision) }
    function Get-CIPPBaselineApprovalPolicy { [pscustomobject]@{ requireApproval = $script:GlobalApproval } }
    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/GitHub/Test-CIPPRepoSource.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Get-CIPPTenantLookup.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Baselines/Get-CIPPBaseline.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Baselines/Get-CIPPBaselineWorkItems.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Baselines/Publish-CIPPBaselineRevision.ps1')

    $script:Tenants = @(
        [pscustomobject]@{ customerId = 'cid-north'; defaultDomainName = 'northwind.example'; displayName = 'Northwind' }
        [pscustomobject]@{ customerId = 'cid-fab'; defaultDomainName = 'fabrikam.example'; displayName = 'Fabrikam' }
        [pscustomobject]@{ customerId = 'cid-tail'; defaultDomainName = 'tailspin.example'; displayName = 'Tailspin' }
    )
    $script:Groups = @([pscustomobject]@{ Id = 'grp-pilot'; Name = 'Pilot'; Members = @([pscustomobject]@{ defaultDomainName = 'fabrikam.example' }) })

    # Delta rows as New-CIPPBaseline writes them for the approved revision: one per tenant scope.
    function script:New-Delta([string]$Tenant, [string]$Standard, $Variables, [int]$Stage = 1) {
        [pscustomobject]@{
            PartitionKey = 'standardItem'; RowKey = "tenant_$Tenant-$Standard-s$Stage-bl-1"; standardName = $Standard; templateId = 'bl-1'
            scope = 'tenant'; scopeId = $Tenant; scopeName = $Tenant; stage = $Stage
            expectedValue = ($Variables | ConvertTo-Json -Compress); remediateEnabled = $true; alertEnabled = $true; alertOnRemediate = $false
        }
    }

    function script:Set-Store {
        param($PilotTenants = '[]', $Pending, [bool]$RequireApproval = $false)
        $script:Rollout = [pscustomobject]@{
            PartitionKey = 'rollout'; RowKey = 'bl-1'; templateName = 'Security'; description = ''
            Stages = '[{"name":"Default","logic":"and","conditions":[]}]'
            assignedTo = '[]'; excludedTo = '[]'; excludedTenants = '[]'
            pilotTenants = $PilotTenants; requireApproval = $RequireApproval; updatedAt = 100; updatedBy = 'author@example'
        }
        $script:Deltas = @(
            foreach ($Tenant in 'cid-north', 'cid-fab', 'cid-tail') { New-Delta $Tenant 'DisableGuests' @{ days = 30 } }
        )
        $script:PendingRow = $Pending
        Mock Get-CIPPAzDataTableEntity {
            param($Context, $Filter)
            if ($Filter -like "*PartitionKey eq 'rollout'*") { @($script:Rollout) }
            elseif ($Filter -like "*PartitionKey eq 'pending'*") { if ($script:PendingRow) { @($script:PendingRow) } }
            elseif ($Filter -like "*templateId eq 'bl-1'*") { $script:Deltas }
            else { @() }
        }
    }

    # The editor payload a pending save stores: DisableGuests reconfigured, AuditLog added.
    $script:PendingPayload = @{
        GUID = 'bl-1'; templateName = 'Security v2'; description = 'tighter'
        assignedTenants = @(@{ label = 'Northwind'; value = 'northwind.example'; type = 'Tenant' })
        excludedTenants = @(); pilotTenants = @(@{ label = 'Pilot'; value = 'grp-pilot'; type = 'Group' }); requireApproval = $true
        stages = @(@{
                name = 'Default'; logic = 'and'; conditions = @()
                standards = @(
                    @{ standard = 'DisableGuests'; instance = 'DisableGuests'; variables = @{ days = 7 }; remediateEnabled = $true; alertEnabled = $true; alertOnRemediate = $false }
                    @{ standard = 'AuditLog'; instance = 'AuditLog'; variables = @{}; remediateEnabled = $false; alertEnabled = $true; alertOnRemediate = $false }
                )
            })
    } | ConvertTo-Json -Depth 20 -Compress
    $script:Pending = [pscustomobject]@{
        PartitionKey = 'pending'; RowKey = 'bl-1'; Payload = $script:PendingPayload
        proposedBy = 'author@example'; proposedAt = 200; basedOnUpdatedAt = 100
    }
}

Describe 'Get-CIPPBaseline pending revision' {
    BeforeEach { $script:GlobalApproval = $false }

    It 'reports no pending revision and no pilot tenants by default' {
        Set-Store
        $Baseline = Get-CIPPBaseline -ID 'bl-1'
        $Baseline.pendingRevision | Should -BeNullOrEmpty
        @($Baseline.tenantStates.Where({ $_.pilot })).Count | Should -Be 0
        $Baseline.approvalRequired | Should -BeFalse
    }

    It 'rebuilds the pending stages from the payload and flags only the pilot group members' {
        Set-Store -PilotTenants '[{"label":"Pilot","value":"grp-pilot","type":"Group"}]' -Pending $script:Pending
        $Baseline = Get-CIPPBaseline -ID 'bl-1'
        $Baseline.pendingRevision.proposedBy | Should -Be 'author@example'
        $Baseline.pendingRevision.stale | Should -BeFalse
        @($Baseline.pendingRevision.pilotTenants) | Should -Be @('fabrikam.example')
        @($Baseline.pendingRevision.stages[0].standards) | Should -Be @('AuditLog', 'DisableGuests')
        ($Baseline.pendingRevision.stages[0].standardsConfig.Where({ $_.instance -eq 'DisableGuests' }))[0].variables.days | Should -Be 7
        $Baseline.pendingRevision.template.templateName | Should -Be 'Security v2'
        @($Baseline.tenantStates.Where({ $_.pilot }).tenantFilter) | Should -Be @('fabrikam.example')
        # The approved revision is untouched.
        @($Baseline.stages[0].standards) | Should -Be @('DisableGuests')
    }

    It 'takes the pilot set from the approved revision, never from the proposal' {
        # The payload names grp-pilot, but the approved revision has no pilot tenants.
        Set-Store -PilotTenants '[]' -Pending $script:Pending
        $Baseline = Get-CIPPBaseline -ID 'bl-1'
        $Baseline.pendingRevision | Should -Not -BeNullOrEmpty
        @($Baseline.tenantStates.Where({ $_.pilot })).Count | Should -Be 0
    }

    It 'ignores pilot tenants that are not assigned' {
        Set-Store -PilotTenants '[{"label":"Other","value":"other.example","type":"Tenant"}]' -Pending $script:Pending
        @((Get-CIPPBaseline -ID 'bl-1').pendingRevision.pilotTenants).Count | Should -Be 0
    }

    It 'marks the revision stale when the approved revision changed after it was proposed' {
        $Stale = $script:Pending.PSObject.Copy()
        $Stale.basedOnUpdatedAt = 50
        Set-Store -Pending $Stale
        (Get-CIPPBaseline -ID 'bl-1').pendingRevision.stale | Should -BeTrue
    }

    It 'requires approval when the baseline or the global policy says so' {
        Set-Store -RequireApproval $true
        (Get-CIPPBaseline -ID 'bl-1').approvalRequired | Should -BeTrue
        Set-Store
        $script:GlobalApproval = $true
        (Get-CIPPBaseline -ID 'bl-1').approvalRequired | Should -BeTrue
    }
}

Describe 'Get-CIPPBaselineWorkItems picks the revision per tenant' {
    BeforeEach { $script:GlobalApproval = $false }

    It 'runs the pending revision on pilot tenants and the approved one everywhere else' {
        Set-Store -PilotTenants '[{"label":"Fabrikam","value":"cid-fab","type":"Tenant"}]' -Pending $script:Pending
        $Items = @(Get-CIPPBaselineWorkItems)
        $Pilot = @($Items.Where({ $_.TenantFilter -eq 'fabrikam.example' }))
        @($Pilot.Standard | Sort-Object) | Should -Be @('AuditLog', 'DisableGuests')
        $Pilot.Where({ $_.Standard -eq 'DisableGuests' })[0].Variables.days | Should -Be 7
        foreach ($Tenant in 'northwind.example', 'tailspin.example') {
            $Others = @($Items.Where({ $_.TenantFilter -eq $Tenant }))
            @($Others.Standard) | Should -Be @('DisableGuests')
            $Others[0].Variables.days | Should -Be 30
        }
    }

    It 'runs the approved revision everywhere once there is no pending revision' {
        Set-Store -PilotTenants '[{"label":"Fabrikam","value":"cid-fab","type":"Tenant"}]'
        $Items = @(Get-CIPPBaselineWorkItems)
        @($Items.Where({ $_.Standard -eq 'AuditLog' })).Count | Should -Be 0
        @($Items.Where({ $_.Variables.days -ne 30 })).Count | Should -Be 0
    }
}

Describe 'Publish-CIPPBaselineRevision' {
    BeforeEach {
        $script:GlobalApproval = $false
        Set-Store -Pending $script:Pending
        Mock New-CIPPBaseline { @{ GUID = $Baseline.GUID; DeltaCount = 2 } }
        Mock Remove-CIPPAzDataTableEntity { }
        Mock Write-LogMessage { }
    }

    It 'saves the pending payload through New-CIPPBaseline with who proposed and approved it' {
        $Result = Publish-CIPPBaselineRevision -GUID 'bl-1' -User 'approver@example' -Approved
        Should -Invoke New-CIPPBaseline -Times 1 -Exactly -ParameterFilter {
            $Baseline.GUID -eq 'bl-1' -and $Baseline.templateName -eq 'Security v2' -and $User -eq 'author@example' -and
            $Revision.ProposedBy -eq 'author@example' -and $Revision.ApprovedBy -eq 'approver@example'
        }
        Should -Invoke Remove-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { $Entity.PartitionKey -eq 'pending' }
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $message -like '*Proposed by author@example*approved by approver@example*' }
        $Result.GUID | Should -Be 'bl-1'
    }

    It 'records no approver when promoted without approval' {
        $null = Publish-CIPPBaselineRevision -GUID 'bl-1' -User 'author@example'
        Should -Invoke New-CIPPBaseline -Times 1 -Exactly -ParameterFilter { $Revision.ApprovedBy -eq '' }
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $message -like '*without a second approver*' }
    }

    It 'throws not-found when there is no pending revision' {
        Set-Store
        { Publish-CIPPBaselineRevision -GUID 'bl-1' -User 'x' } | Should -Throw -ExceptionType ([System.Management.Automation.ItemNotFoundException])
        Should -Invoke New-CIPPBaseline -Times 0
    }
}
