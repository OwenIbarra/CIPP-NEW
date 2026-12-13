function Invoke-ExecVacationMode {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        Identity.VacationMode.ReadWrite,CIPP.Scheduler.ReadWrite
    .SYNOPSIS
        Run a Vacation Mode task now
    .DESCRIPTION
        Runs one Vacation Mode scheduled task immediately instead of waiting for its scheduled time, for example to end a vacation early. Only tasks Vacation Mode created can be run here.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    # The RowKey of the Vacation Mode task to run
    $RowKey = $Request.Body.RowKey
    if (-not $RowKey) {
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{ Results = 'RowKey is required.' }
            })
    }

    try {
        $Table = Get-CIPPTable -TableName 'ScheduledTasks'
        $Task = Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq 'ScheduledTask' and RowKey eq '$(ConvertTo-CIPPODataFilterValue -Value $RowKey -Type String)'"
        if (-not $Task) {
            throw [System.Management.Automation.ItemNotFoundException]::new('This vacation mode task no longer exists.')
        }
        $Permission = Get-CIPPVacationTaskPermission -Task $Task
        if (-not $Permission) {
            throw [System.UnauthorizedAccessException]::new('This scheduled task is not a vacation mode task.')
        }
        Assert-CippTenantAccess -Request $Request -TenantFilter $Task.Tenant -RequiredPermission $Permission
    } catch {
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
        $Sev = if ([int]$StatusCode -ge 500) { 'Error' } else { 'Warning' }
        Write-LogMessage -headers $Headers -API $APIName -tenant ($Task.Tenant ?? 'Global') -message "Could not run vacation mode task $RowKey : $($_.Exception.Message)" -Sev $Sev -LogData (Get-CippException -Exception $_)
        return ([HttpResponseContext]@{
                StatusCode = $StatusCode
                Body       = @{ Results = $_.Exception.Message }
            })
    }

    $ForwardRequest = @{
        Params  = $Request.Params
        Headers = $Headers
        Query   = @{}
        Body    = [pscustomobject]@{ RowKey = $RowKey; RunNow = $true }
    }
    return Invoke-AddScheduledItem -Request $ForwardRequest -TriggerMetadata $TriggerMetadata
}
