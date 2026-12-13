# The Vacation Mode list page reads and acts on scheduled tasks through ListVacationMode, ExecVacationMode and
# RemoveVacationMode, so a technician with only Identity.VacationMode does not need the scheduler permission. These
# endpoints must only ever touch tasks Vacation Mode created, and tasks that change mailbox access, forwarding, group
# membership or create a CA policy still need the permission that scheduled them.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $VacationDir = Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Identity/Administration/VacationMode'

    class HttpResponseContext {
        [object]$StatusCode
        [object]$Body
    }
    $Accelerators = [PSObject].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not ('HttpStatusCode' -as [type])) { $Accelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode]) }

    function Get-CIPPTable { param($TableName) @{ TableName = $TableName } }
    function Get-CIPPAzDataTableEntity { param($TableName, $Filter, $Property) }
    function ConvertTo-CIPPODataFilterValue { param($Value, $Type) $Value }
    function Assert-CippTenantAccess { param($Request, $TenantFilter, $RequiredPermission) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function Get-CippException { param($Exception) @{ NormalizedError = "$Exception" } }
    function Invoke-ListScheduledItems { param($Request, $TriggerMetadata) }
    function Invoke-AddScheduledItem { param($Request, $TriggerMetadata) }
    function Invoke-RemoveScheduledItem { param($Request, $TriggerMetadata) }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CIPPVacationTaskPermission.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CippErrorStatusCode.ps1')
    . (Join-Path $VacationDir 'Invoke-ListVacationMode.ps1')
    . (Join-Path $VacationDir 'Invoke-ExecVacationMode.ps1')
    . (Join-Path $VacationDir 'Invoke-RemoveVacationMode.ps1')

    function New-Task($Name, $Command, $RowKey = 'task-1') {
        [pscustomobject]@{ PartitionKey = 'ScheduledTask'; RowKey = $RowKey; Name = $Name; Command = $Command; Tenant = 'contoso.example' }
    }
    function New-VacationRequest($Endpoint, $Body = @{}, $Query = @{}) {
        [pscustomobject]@{
            Params  = @{ CIPPEndpoint = $Endpoint }
            Headers = @{ 'x-ms-client-principal-name' = 'tech@msp.example' }
            Query   = [pscustomobject]$Query
            Body    = [pscustomobject]$Body
        }
    }
}

Describe 'Get-CIPPVacationTaskPermission' {
    It '<Name> -> <Expect>' -ForEach @(
        @{ Name = 'Add CA Exclusion Vacation Mode: Require MFA'; Command = 'Add-CIPPGroupMember'; Expect = 'Identity.VacationMode.ReadWrite,CIPP.Scheduler.ReadWrite' }
        @{ Name = 'Remove CA Exclusion Vacation Mode: Require MFA'; Command = 'Remove-CIPPGroupMember'; Expect = 'Identity.VacationMode.ReadWrite,CIPP.Scheduler.ReadWrite' }
        @{ Name = 'Add Location Alert Exclusion Vacation Mode: a@contoso.example'; Command = 'Set-CIPPAuditLogUserExclusion'; Expect = 'Identity.VacationMode.ReadWrite,CIPP.Scheduler.ReadWrite' }
        @{ Name = 'Remove OOO Vacation Mode: a@contoso.example'; Command = 'Set-CIPPVacationOOO'; Expect = 'Identity.VacationMode.ReadWrite,CIPP.Scheduler.ReadWrite' }
        @{ Name = 'Remove Mailbox Vacation Mode: b -> a'; Command = 'Set-CIPPMailboxVacation'; Expect = 'Exchange.Mailbox.ReadWrite,CIPP.Scheduler.ReadWrite' }
        @{ Name = 'Add Forwarding Vacation Mode: a -> b'; Command = 'Set-CIPPVacationForwarding'; Expect = 'Exchange.Mailbox.ReadWrite,CIPP.Scheduler.ReadWrite' }
        @{ Name = 'Remove Group Membership Vacation Mode: Sales - a'; Command = 'Set-CIPPVacationGroupMembership'; Expect = 'Identity.Group.ReadWrite,CIPP.Scheduler.ReadWrite' }
        @{ Name = 'Create Travel Policy Vacation Mode: Travel Policy a'; Command = 'New-CIPPTravelPolicy'; Expect = 'Tenant.ConditionalAccess.ReadWrite,CIPP.Scheduler.ReadWrite' }
        @{ Name = 'Remove Travel Policy Vacation Mode: Travel Policy a'; Command = 'Remove-CIPPTravelPolicy'; Expect = 'Tenant.ConditionalAccess.ReadWrite,CIPP.Scheduler.ReadWrite' }
        # Not Vacation Mode: a name that looks like it with another command, the right command with another name
        @{ Name = 'Add CA Exclusion Vacation Mode: Require MFA'; Command = 'Remove-CIPPUser'; Expect = $null }
        @{ Name = 'Weekly group cleanup'; Command = 'Add-CIPPGroupMember'; Expect = $null }
        @{ Name = 'My Vacation notes'; Command = 'Set-CIPPVacationOOO'; Expect = $null }
    ) {
        Get-CIPPVacationTaskPermission -Task (New-Task $Name $Command) | Should -Be $Expect
    }
}

Describe 'Invoke-ListVacationMode' {
    BeforeEach {
        Mock Invoke-ListScheduledItems {
            [HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::OK
                Body       = @(
                    New-Task 'Remove CA Exclusion Vacation Mode: Require MFA' 'Remove-CIPPGroupMember' 'a'
                    New-Task 'Add CA Exclusion Vacation Mode: Require MFA' 'Remove-CIPPUser' 'b'
                    New-Task 'Add Mailbox Vacation Mode: b -> a' 'Set-CIPPMailboxVacation' 'c'
                )
            }
        }
    }

    It 'returns only Vacation Mode tasks' {
        $Response = Invoke-ListVacationMode -Request (New-VacationRequest 'ListVacationMode' -Query @{ tenantFilter = 'contoso.example' })

        $Response.StatusCode | Should -Be ([HttpStatusCode]::OK)
        @($Response.Body.RowKey) | Should -Be @('a', 'c')
    }

    It 'asks the scheduler for vacation tasks on the requested tenant, checked against its own endpoint' {
        $null = Invoke-ListVacationMode -Request (New-VacationRequest 'ListVacationMode' -Query @{ tenantFilter = 'contoso.example'; Id = 'other'; ShowHidden = $true })

        Should -Invoke Invoke-ListScheduledItems -Times 1 -Exactly -ParameterFilter {
            $Request.Params.CIPPEndpoint -eq 'ListVacationMode' -and
            $Request.Query.SearchTitle -eq '*Vacation Mode:*' -and
            $Request.Query.tenantFilter -eq 'contoso.example' -and
            -not $Request.Query.ContainsKey('Id') -and -not $Request.Query.ContainsKey('ShowHidden')
        }
    }

    It 'returns an empty list when there are no tasks' {
        Mock Invoke-ListScheduledItems { [HttpResponseContext]@{ StatusCode = [HttpStatusCode]::OK; Body = @() } }

        $Response = Invoke-ListVacationMode -Request (New-VacationRequest 'ListVacationMode')

        $Response.Body.GetType().IsArray | Should -BeTrue
        $Response.Body.Count | Should -Be 0
    }
}

Describe 'Invoke-ExecVacationMode and Invoke-RemoveVacationMode' {
    BeforeEach {
        $script:StoredTask = New-Task 'Remove CA Exclusion Vacation Mode: Require MFA' 'Remove-CIPPGroupMember'
        Mock Get-CIPPAzDataTableEntity { $script:StoredTask }
        Mock Assert-CippTenantAccess { }
        Mock Write-LogMessage { }
        Mock Invoke-AddScheduledItem { [HttpResponseContext]@{ StatusCode = [HttpStatusCode]::OK; Body = @{ Results = 'ran' } } }
        Mock Invoke-RemoveScheduledItem { [HttpResponseContext]@{ StatusCode = [HttpStatusCode]::OK; Body = @{ Results = 'removed' } } }
    }

    It 'runs a Vacation Mode task now through the scheduler' {
        $Response = Invoke-ExecVacationMode -Request (New-VacationRequest 'ExecVacationMode' -Body @{ RowKey = 'task-1' })

        $Response.Body.Results | Should -Be 'ran'
        Should -Invoke Assert-CippTenantAccess -Times 1 -Exactly -ParameterFilter {
            $TenantFilter -eq 'contoso.example' -and $RequiredPermission -eq 'Identity.VacationMode.ReadWrite,CIPP.Scheduler.ReadWrite'
        }
        Should -Invoke Invoke-AddScheduledItem -Times 1 -Exactly -ParameterFilter {
            $Request.Body.RowKey -eq 'task-1' -and $Request.Body.RunNow -eq $true -and $Request.Params.CIPPEndpoint -eq 'ExecVacationMode'
        }
    }

    It 'cancels a Vacation Mode task through the scheduler' {
        $Response = Invoke-RemoveVacationMode -Request (New-VacationRequest 'RemoveVacationMode' -Body @{ ID = 'task-1' })

        $Response.Body.Results | Should -Be 'removed'
        Should -Invoke Invoke-RemoveScheduledItem -Times 1 -Exactly -ParameterFilter { $Request.Query.id -eq 'task-1' }
    }

    Context '<Endpoint>' -ForEach @(
        @{ Endpoint = 'ExecVacationMode'; Key = 'RowKey'; Forward = 'Invoke-AddScheduledItem' }
        @{ Endpoint = 'RemoveVacationMode'; Key = 'ID'; Forward = 'Invoke-RemoveScheduledItem' }
    ) {
        BeforeAll {
            function Invoke-Endpoint($Body) {
                & "Invoke-$Endpoint" -Request (New-VacationRequest $Endpoint -Body $Body)
            }
        }

        It 'needs a task id' {
            $Response = Invoke-Endpoint @{}

            $Response.StatusCode | Should -Be ([HttpStatusCode]::BadRequest)
            Should -Invoke $Forward -Times 0 -Exactly
        }

        It 'answers 404 for a task that no longer exists' {
            Mock Get-CIPPAzDataTableEntity { }

            $Response = Invoke-Endpoint @{ $Key = 'gone' }

            $Response.StatusCode | Should -Be ([HttpStatusCode]::NotFound)
            Should -Invoke $Forward -Times 0 -Exactly
        }

        It 'refuses a scheduled task Vacation Mode did not create' {
            $script:StoredTask = New-Task 'Offboard user' 'Invoke-CIPPOffboardingJob'

            $Response = Invoke-Endpoint @{ $Key = 'task-1' }

            $Response.StatusCode | Should -Be ([HttpStatusCode]::Forbidden)
            Should -Invoke Assert-CippTenantAccess -Times 0 -Exactly
            Should -Invoke $Forward -Times 0 -Exactly
            Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Warning' }
        }

        It 'asks for the mailbox permission on a mailbox task and refuses without it' {
            $script:StoredTask = New-Task 'Remove Mailbox Vacation Mode: b -> a' 'Set-CIPPMailboxVacation'
            Mock Assert-CippTenantAccess { throw [System.UnauthorizedAccessException]::new('no mailbox rights') }

            $Response = Invoke-Endpoint @{ $Key = 'task-1' }

            $Response.StatusCode | Should -Be ([HttpStatusCode]::Forbidden)
            Should -Invoke Assert-CippTenantAccess -Times 1 -Exactly -ParameterFilter { $RequiredPermission -eq 'Exchange.Mailbox.ReadWrite,CIPP.Scheduler.ReadWrite' }
            Should -Invoke $Forward -Times 0 -Exactly
        }

        It 'answers 500 and logs an error when the task table cannot be read' {
            Mock Get-CIPPAzDataTableEntity { throw 'storage down' }

            $Response = Invoke-Endpoint @{ $Key = 'task-1' }

            $Response.StatusCode | Should -Be ([HttpStatusCode]::InternalServerError)
            Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Error' }
        }
    }
}
