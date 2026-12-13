# Staged baseline rollout endpoints (issue #1468): saving a pending revision, promoting it,
# the second-approver rule and the global approval policy.

BeforeAll {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    ([PSObject].Assembly.GetType('System.Management.Automation.TypeAccelerators')).GetMethod('Add').Invoke(
        $null, @('HttpStatusCode', [System.Net.HttpStatusCode]))
    class HttpResponseContext { [int]$StatusCode; [object]$Body }

    function Get-CIPPTable { param($TableName) @{ Context = 'stub' } }
    function Get-CIPPAzDataTableEntity { param($Context, $Filter) }
    function Add-CIPPAzDataTableEntity { param($Context, $Entity, [switch]$Force) }
    function Remove-CIPPAzDataTableEntity { param($Context, $Entity, [switch]$Force) }
    function ConvertTo-CIPPODataFilterValue { param($Value, $Type) "$Value" }
    function Get-CIPPBaseline { param($ID, [switch]$ResolveIdentityLabels) }
    function Get-CIPPBaselineOutOfScopeAssignment { param($Assignments) }
    function Get-CIPPBaselineApprovalPolicy { [pscustomobject]@{ requireApproval = $script:GlobalApproval } }
    function New-CIPPBaseline { param($Baseline, $User, $Source, $SHA, $SourcePath, [bool]$LocalChanges, $Managed, $Revision) }
    function Publish-CIPPBaselineRevision { param($GUID, $User, [switch]$Approved, $Headers) }
    function Test-CIPPRepoSource { param($Source) $false }
    function Get-CippException { param($Exception) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/Get-CippErrorStatusCode.ps1')
    $Standards = Join-Path $BackendRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Tenant/Standards'
    . (Join-Path $Standards 'Invoke-AddBaseline.ps1')
    . (Join-Path $Standards 'Invoke-ExecBaselineRevision.ps1')
    . (Join-Path $Standards 'Invoke-ExecApproveBaselineRevision.ps1')
    . (Join-Path $BackendRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/CIPP/Settings/Invoke-ExecBaselineApprovalPolicy.ps1')

    $script:NewRequest = {
        param($Endpoint, $Body, $User = 'author@example')
        $Principal = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes((@{ userDetails = $User } | ConvertTo-Json)))
        [pscustomobject]@{
            Params  = @{ CIPPEndpoint = $Endpoint }
            Headers = @{ 'x-ms-client-principal' = $Principal }
            Body    = ($Body | ConvertTo-Json -Depth 10 | ConvertFrom-Json)
        }
    }
    $script:Payload = {
        param($Guid)
        $Body = @{
            templateName = 'Security'; assignedTenants = @(@{ label = 'Northwind'; value = 'northwind.example'; type = 'Tenant' })
            stages = @(@{ name = 'Default'; logic = 'and'; conditions = @(); standards = @(@{ standard = 'DisableGuests'; instance = 'DisableGuests'; variables = @{ days = 7 } }) })
        }
        if ($Guid) { $Body.GUID = $Guid }
        $Body
    }
}

Describe 'Invoke-AddBaseline staged saves' {
    BeforeEach {
        $script:GlobalApproval = $false
        $script:Existing = [pscustomobject]@{ PartitionKey = 'rollout'; RowKey = 'bl-1'; requireApproval = $false; updatedAt = 100 }
        $script:ExistingPending = $null
        Mock Get-CIPPAzDataTableEntity {
            if ($Filter -like "*PartitionKey eq 'rollout'*") { $script:Existing }
            elseif ($Filter -like "*PartitionKey eq 'pending'*") { $script:ExistingPending }
        }
        Mock Get-CIPPBaseline { [pscustomobject]@{ assignments = @() } }
        Mock Add-CIPPAzDataTableEntity { }
        Mock Remove-CIPPAzDataTableEntity { }
        Mock New-CIPPBaseline { @{ GUID = $Baseline.GUID ?? 'new-guid'; DeltaCount = 1 } }
    }

    It 'saves directly, as today, when nothing asks for a pending revision' {
        $Response = Invoke-AddBaseline -Request (& $script:NewRequest 'AddBaseline' (& $script:Payload 'bl-1'))
        $Response.StatusCode | Should -Be 200
        Should -Invoke New-CIPPBaseline -Times 1 -Exactly
        Should -Invoke Add-CIPPAzDataTableEntity -Times 0
    }

    It 'stores a pending revision, not the live baseline, with saveAsPending' {
        $Body = & $script:Payload 'bl-1'
        $Body.saveAsPending = $true
        $Response = Invoke-AddBaseline -Request (& $script:NewRequest 'AddBaseline' $Body)
        $Response.StatusCode | Should -Be 200
        $Response.Body.Metadata.pending | Should -BeTrue
        Should -Invoke New-CIPPBaseline -Times 0
        Should -Invoke Add-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter {
            $Entity.PartitionKey -eq 'pending' -and $Entity.RowKey -eq 'bl-1' -and $Entity.proposedBy -eq 'author@example' -and
            $Entity.basedOnUpdatedAt -eq 100 -and $Entity.Payload -notlike '*saveAsPending*' -and $Entity.Payload -like '*"days":7*'
        }
    }

    It 'forces a pending revision when the baseline requires approval' {
        $script:Existing.requireApproval = $true
        $Response = Invoke-AddBaseline -Request (& $script:NewRequest 'AddBaseline' (& $script:Payload 'bl-1'))
        $Response.Body.Metadata.pending | Should -BeTrue
        $Response.Body.Results | Should -BeLike '*second user*'
        Should -Invoke New-CIPPBaseline -Times 0
    }

    It 'creates a new baseline with no standards under the global rule and keeps its content pending' {
        $script:GlobalApproval = $true
        $script:Existing = $null
        $Body = & $script:Payload
        $Body.pilotTenants = @(@{ label = 'All'; value = 'AllTenants' })
        $Response = Invoke-AddBaseline -Request (& $script:NewRequest 'AddBaseline' $Body)
        $Response.Body.Metadata.pending | Should -BeTrue
        Should -Invoke New-CIPPBaseline -Times 1 -Exactly -ParameterFilter {
            @($Baseline.stages[0].standards).Count -eq 0 -and @($Baseline.pilotTenants).Count -eq 0
        }
        Should -Invoke Add-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { $Entity.PartitionKey -eq 'pending' -and $Entity.Payload -like '*DisableGuests*' }
    }

    It 'discards a pending revision when the baseline is saved directly' {
        $script:ExistingPending = [pscustomobject]@{ PartitionKey = 'pending'; RowKey = 'bl-1'; proposedBy = 'someone@example' }
        $null = Invoke-AddBaseline -Request (& $script:NewRequest 'AddBaseline' (& $script:Payload 'bl-1'))
        Should -Invoke Remove-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { $Entity.PartitionKey -eq 'pending' }
    }
}

Describe 'Promoting a pending revision' {
    BeforeEach {
        $script:Baseline = [pscustomobject]@{
            GUID = 'bl-1'; templateName = 'Security'; assignments = @(); approvalRequired = $false
            pendingRevision = [pscustomobject]@{ proposedBy = 'author@example'; template = [pscustomobject]@{ assignments = @() } }
        }
        $script:OutOfScope = @()
        Mock Get-CIPPBaseline { $script:Baseline }
        Mock Get-CIPPBaselineOutOfScopeAssignment { $script:OutOfScope }
        Mock Publish-CIPPBaselineRevision { @{ Message = 'promoted' } }
        Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ PartitionKey = 'pending'; RowKey = 'bl-1' } }
        Mock Remove-CIPPAzDataTableEntity { }
        Mock Write-LogMessage { }
    }

    It 'lets the author promote when no approval is required' {
        $Response = Invoke-ExecBaselineRevision -Request (& $script:NewRequest 'ExecBaselineRevision' @{ ID = 'bl-1'; Action = 'Promote' })
        $Response.StatusCode | Should -Be 200
        Should -Invoke Publish-CIPPBaselineRevision -Times 1 -Exactly -ParameterFilter { -not $Approved -and $User -eq 'author@example' }
    }

    It 'refuses a plain promote when approval is required' {
        $script:Baseline.approvalRequired = $true
        $Response = Invoke-ExecBaselineRevision -Request (& $script:NewRequest 'ExecBaselineRevision' @{ ID = 'bl-1'; Action = 'Promote' })
        $Response.StatusCode | Should -Be 403
        Should -Invoke Publish-CIPPBaselineRevision -Times 0
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Warning' }
    }

    It 'discards the pending row and logs who discarded it' {
        $Response = Invoke-ExecBaselineRevision -Request (& $script:NewRequest 'ExecBaselineRevision' @{ ID = 'bl-1'; Action = 'Discard' } 'other@example')
        $Response.StatusCode | Should -Be 200
        Should -Invoke Remove-CIPPAzDataTableEntity -Times 1 -Exactly
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $message -like '*Discarded by other@example*' -and $Sev -eq 'Info' }
    }

    It 'rejects an unknown action before touching anything' {
        $Response = Invoke-ExecBaselineRevision -Request (& $script:NewRequest 'ExecBaselineRevision' @{ ID = 'bl-1'; Action = 'Merge' })
        $Response.StatusCode | Should -Be 400
        Should -Invoke Get-CIPPBaseline -Times 0
    }

    It 'returns 404 when there is nothing pending' {
        $script:Baseline.pendingRevision = $null
        (Invoke-ExecApproveBaselineRevision -Request (& $script:NewRequest 'ExecApproveBaselineRevision' @{ ID = 'bl-1' } 'approver@example')).StatusCode | Should -Be 404
    }

    It 'lets a second user approve and promote' {
        $script:Baseline.approvalRequired = $true
        $Response = Invoke-ExecApproveBaselineRevision -Request (& $script:NewRequest 'ExecApproveBaselineRevision' @{ ID = 'bl-1' } 'approver@example')
        $Response.StatusCode | Should -Be 200
        Should -Invoke Publish-CIPPBaselineRevision -Times 1 -Exactly -ParameterFilter { $Approved -and $User -eq 'approver@example' }
    }

    It 'refuses the author approving their own revision, whatever the casing' {
        $Response = Invoke-ExecApproveBaselineRevision -Request (& $script:NewRequest 'ExecApproveBaselineRevision' @{ ID = 'bl-1' } 'Author@Example')
        $Response.StatusCode | Should -Be 403
        Should -Invoke Publish-CIPPBaselineRevision -Times 0
    }

    It 'refuses an approver without access to every assigned tenant' {
        $script:OutOfScope = @('tailspin.example')
        $Response = Invoke-ExecApproveBaselineRevision -Request (& $script:NewRequest 'ExecApproveBaselineRevision' @{ ID = 'bl-1' } 'approver@example')
        $Response.StatusCode | Should -Be 403
        Should -Invoke Publish-CIPPBaselineRevision -Times 0
    }
}

Describe 'Invoke-ExecBaselineApprovalPolicy' {
    BeforeEach { Mock Add-CIPPAzDataTableEntity { } }

    It 'stores the switch' {
        $Response = Invoke-ExecBaselineApprovalPolicy -Request (& $script:NewRequest 'ExecBaselineApprovalPolicy' @{ requireApproval = $true })
        $Response.StatusCode | Should -Be 200
        Should -Invoke Add-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { $Entity.PartitionKey -eq 'BaselineApproval' -and $Entity.requireApproval -eq $true }
    }

    It 'rejects a value that is not a boolean' {
        (Invoke-ExecBaselineApprovalPolicy -Request (& $script:NewRequest 'ExecBaselineApprovalPolicy' @{ requireApproval = 'yes' })).StatusCode | Should -Be 400
        Should -Invoke Add-CIPPAzDataTableEntity -Times 0
    }
}
