# Identity.VacationMode lets a technician run Vacation Mode without Conditional Access, scheduler, mailbox or group
# rights. The decisions here use every entrypoint's real .ROLE line, so a role that only holds the Vacation Mode
# permission is checked against the whole API, not a hand-picked list of endpoints.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $AuthDir = Join-Path $RepoRoot 'Modules/CIPPCore/Public/Authentication'
    $PrivateAuthDir = Join-Path $RepoRoot 'Modules/CIPPCore/Private/Authentication'
    $EntrypointRoot = Join-Path $RepoRoot 'Modules/CIPPHTTP/Public'

    class HttpResponseContext { [object]$StatusCode; [object]$Body; [object]$ContentType }
    $Accelerators = [PSObject].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not ('HttpStatusCode' -as [type])) { $Accelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode]) }

    function Get-CippApiClient { param($AppId) }
    function Test-IpInRange { param($IPAddress, $Range) $false }
    function Get-CIPPRolePermissions { param($Role) }
    function Get-Tenants { param([switch]$IncludeErrors, $TenantFilter) }
    function Get-CIPPRoleIPRanges { param($Roles) @('Any') }
    function Test-CIPPAccessUserRole { param($User) $User }
    function Resolve-CippImpersonation { param($User, $Request) [pscustomobject]@{ User = $User; Impersonating = $null; RealRoles = $User.userRoles } }
    function Get-CippAllowedPermissions { param($UserRoles) @() }
    function Expand-CIPPTenantGroups { param($TenantFilter) }
    function Get-CippAccessScopeVersion { 'v1' }
    function Write-LogMessage { param($message, $API, $tenant, $sev, $user, $LogData, $headers) }

    . (Join-Path $AuthDir 'Test-CippRoleTenantScope.ps1')
    . (Join-Path $AuthDir '../Get-CIPPTenantLookup.ps1')
    . (Join-Path $AuthDir 'Test-CIPPAccess.ps1')
    . (Join-Path $AuthDir 'Assert-CippTenantAccess.ps1')
    . (Join-Path $AuthDir 'Get-CippAccessScopeRule.ps1')
    . (Join-Path $AuthDir 'Expand-CippScopeTenantItem.ps1')
    . (Join-Path $PrivateAuthDir 'Find-CippBaseRole.ps1')
    . (Join-Path $PrivateAuthDir 'Get-CippRequestIPAddress.ps1')
    . (Join-Path $PrivateAuthDir 'New-CippMeResponse.ps1')

    $script:CIPPBaseRoles = [System.IO.File]::ReadAllText((Join-Path $RepoRoot 'Config/cipp-roles.json')) | ConvertFrom-Json

    # What Craft writes to function-permissions.json: the line after .ROLE and .FUNCTIONALITY of every entrypoint.
    $script:CIPPFunctionPermissions = @{}
    foreach ($File in Get-ChildItem -Path $EntrypointRoot -Filter 'Invoke-*.ps1' -File -Recurse) {
        $Lines = [System.IO.File]::ReadAllLines($File.FullName)
        $Entry = @{}
        for ($i = 0; $i -lt $Lines.Count - 1; $i++) {
            if ($Lines[$i] -match '^\s*\.ROLE\s*$') { $Entry['Role'] = $Lines[$i + 1].Trim() }
            if ($Lines[$i] -match '^\s*\.FUNCTIONALITY\s*$') { $Entry['Functionality'] = $Lines[$i + 1].Trim() }
        }
        if ($Entry['Functionality'] -match 'Entrypoint' -and $Entry['Role']) { $script:CIPPFunctionPermissions[$File.BaseName] = $Entry }
    }

    $script:Tenants = @(1..2 | ForEach-Object { [pscustomobject]@{ customerId = "tenant-$_"; defaultDomainName = "t$_.example.com"; initialDomainName = "t$_.onmicrosoft.com" } })

    function New-Role($Name, $Permissions, $Allowed = @('AllTenants')) {
        [pscustomobject]@{ Role = $Name; Permissions = @($Permissions); AllowedTenants = @($Allowed); BlockedTenants = @(); BlockedEndpoints = @() }
    }
    $script:RoleDefs = @{
        # What the role editor saves for Identity > VacationMode = Read/Write: the ReadWrite grant carries the Read
        'vacation'     = New-Role 'vacation' @('CIPP.Core.Read', 'Identity.VacationMode.Read', 'Identity.VacationMode.ReadWrite')
        'vacation-t1'  = New-Role 'vacation-t1' @('CIPP.Core.Read', 'Identity.VacationMode.Read', 'Identity.VacationMode.ReadWrite') @('tenant-1')
        'vacation-ro'  = New-Role 'vacation-ro' @('CIPP.Core.Read', 'Identity.VacationMode.Read')
        # How a technician ran Vacation Mode before the permission existed
        'ca-scheduler' = New-Role 'ca-scheduler' @('CIPP.Core.Read', 'Tenant.ConditionalAccess.Read', 'Tenant.ConditionalAccess.ReadWrite', 'CIPP.Scheduler.Read', 'CIPP.Scheduler.ReadWrite', 'CIPP.Alert.Read', 'CIPP.Alert.ReadWrite', 'Exchange.Mailbox.Read', 'Exchange.Mailbox.ReadWrite')
    }

    function New-RoleRequest {
        param([string[]]$Roles, [string]$Endpoint, $Filter = 'tenant-1', $Body = @{})
        $Principal = @{ identityProvider = 'aad'; userId = 'u1'; userDetails = 'tech@msp.example'; userRoles = @('authenticated') + $Roles } | ConvertTo-Json -Compress
        [pscustomobject]@{
            Params  = @{ CIPPEndpoint = $Endpoint }
            Headers = @{
                'x-ms-client-principal'      = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Principal))
                'x-ms-client-principal-name' = 'tech@msp.example'
                'x-forwarded-for'            = '1.2.3.4'
            }
            Query   = @{ tenantFilter = $Filter }
            Body    = $Body
        }
    }
    function Get-AccessDecision {
        param([string[]]$Roles, [string]$Endpoint, $Filter = 'tenant-1')
        try {
            $null = Test-CIPPAccess -Request (New-RoleRequest -Roles $Roles -Endpoint $Endpoint -Filter $Filter)
            'allow'
        } catch {
            'deny'
        }
    }

    $script:VacationEndpoints = @(
        'ListVacationMode'
        'ExecVacationMode'
        'RemoveVacationMode'
        'ExecCAExclusion'
        'ExecScheduleAuditExclusionVacation'
        'ExecScheduleOOOVacation'
    )
}

Describe 'Identity.VacationMode permission' {
    BeforeEach {
        $script:CippAccessScopeRuleCache = @{}
        Mock Get-Tenants { $script:Tenants }
        Mock Get-CIPPRolePermissions {
            param($Role)
            if (-not $script:RoleDefs.ContainsKey($Role)) { throw "Role $Role not found." }
            $script:RoleDefs[$Role]
        }
    }

    It 'loads the real entrypoint roles' {
        $script:CIPPFunctionPermissions.Count | Should -BeGreaterThan 400
    }

    It 'is accepted by exactly the Vacation Mode endpoints' {
        $Granting = @(foreach ($Name in $script:CIPPFunctionPermissions.Keys) {
                if ($script:CIPPFunctionPermissions[$Name]['Role'] -match 'Identity\.VacationMode\.') { $Name -replace '^Invoke-' }
            })
        ($Granting | Sort-Object) | Should -Be ($script:VacationEndpoints | Sort-Object) -Because 'widening the Vacation Mode permission must be a deliberate, reviewed change'
    }

    It 'lets a Vacation Mode-only role call <_>' -ForEach @(
        'ListVacationMode', 'ExecVacationMode', 'RemoveVacationMode', 'ExecCAExclusion', 'ExecScheduleAuditExclusionVacation', 'ExecScheduleOOOVacation'
    ) {
        Get-AccessDecision -Roles 'vacation' -Endpoint $_ | Should -Be 'allow'
    }

    It 'reaches nothing beyond the Vacation Mode endpoints and the sign-in basics' {
        $Unexpected = foreach ($Name in $script:CIPPFunctionPermissions.Keys) {
            $Endpoint = $Name -replace '^Invoke-'
            $Role = $script:CIPPFunctionPermissions[$Name]['Role']
            if ($Role -eq 'Public' -or $Role -match '(^|,)\s*CIPP\.Core\.Read\s*(,|$)' -or $script:VacationEndpoints -contains $Endpoint) { continue }
            if ((Get-AccessDecision -Roles 'vacation' -Endpoint $Endpoint) -eq 'allow') { "$Endpoint ($Role)" }
        }
        @($Unexpected) | Should -BeNullOrEmpty
    }

    It 'cannot reach <_>' -ForEach @(
        'ListConditionalAccessPolicies', 'AddCAPolicy', 'EditCAPolicy', 'RemoveCAPolicy', 'ListNamedLocations',
        'ListScheduledItems', 'AddScheduledItem', 'RemoveScheduledItem',
        'ExecScheduleMailboxVacation', 'ExecScheduleForwardingVacation', 'ExecScheduleGroupMembershipVacation', 'ListOoO'
    ) {
        $script:CIPPFunctionPermissions.ContainsKey("Invoke-$_") | Should -BeTrue
        Get-AccessDecision -Roles 'vacation' -Endpoint $_ | Should -Be 'deny'
    }

    It 'cannot reach any Conditional Access endpoint except the vacation exclusion' {
        $Reached = foreach ($Name in $script:CIPPFunctionPermissions.Keys) {
            if ($script:CIPPFunctionPermissions[$Name]['Role'] -notmatch 'Tenant\.ConditionalAccess\.' -or $Name -eq 'Invoke-ExecCAExclusion') { continue }
            if ((Get-AccessDecision -Roles 'vacation' -Endpoint ($Name -replace '^Invoke-')) -eq 'allow') { $Name }
        }
        @($Reached) | Should -BeNullOrEmpty
    }

    It 'read-only can list but not change Vacation Mode' {
        Get-AccessDecision -Roles 'vacation-ro' -Endpoint 'ListVacationMode' | Should -Be 'allow'
        foreach ($Endpoint in @('ExecVacationMode', 'RemoveVacationMode', 'ExecCAExclusion', 'ExecScheduleOOOVacation')) {
            Get-AccessDecision -Roles 'vacation-ro' -Endpoint $Endpoint | Should -Be 'deny'
        }
    }

    It 'stays inside the role''s tenants' {
        Get-AccessDecision -Roles 'vacation-t1' -Endpoint 'ExecCAExclusion' -Filter 'tenant-1' | Should -Be 'allow'
        Get-AccessDecision -Roles 'vacation-t1' -Endpoint 'ExecCAExclusion' -Filter 'tenant-2' | Should -Be 'deny'
    }

    It 'only grants ExecCAExclusion''s vacation schedule: the endpoint''s own check refuses everything else' {
        $Request = New-RoleRequest -Roles 'vacation' -Endpoint 'ExecCAExclusion'
        { Assert-CippTenantAccess -Request $Request -TenantFilter 'tenant-1' -RequiredPermission 'Tenant.ConditionalAccess.ReadWrite' } | Should -Throw -ExceptionType ([System.UnauthorizedAccessException])
    }

    Context 'roles that ran Vacation Mode before keep working' {
        It '<Roles> can call <Endpoint>' -ForEach @(
            foreach ($Roles in @('ca-scheduler', 'editor', 'admin')) {
                foreach ($Endpoint in @('ListVacationMode', 'ExecVacationMode', 'RemoveVacationMode', 'ExecCAExclusion', 'ExecScheduleAuditExclusionVacation', 'ExecScheduleOOOVacation', 'ExecScheduleMailboxVacation')) {
                    @{ Roles = $Roles; Endpoint = $Endpoint }
                }
            }
        ) {
            Get-AccessDecision -Roles $Roles -Endpoint $Endpoint | Should -Be 'allow'
        }

        It 'ca-scheduler still passes ExecCAExclusion''s Conditional Access check' {
            $Request = New-RoleRequest -Roles 'ca-scheduler' -Endpoint 'ExecCAExclusion'
            { Assert-CippTenantAccess -Request $Request -TenantFilter 'tenant-1' -RequiredPermission 'Tenant.ConditionalAccess.ReadWrite' } | Should -Not -Throw
        }

        It 'the readonly base role can list Vacation Mode but not change it' {
            Get-AccessDecision -Roles 'readonly' -Endpoint 'ListVacationMode' | Should -Be 'allow'
            Get-AccessDecision -Roles 'readonly' -Endpoint 'ExecVacationMode' | Should -Be 'deny'
        }
    }
}
