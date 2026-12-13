function Invoke-RemoveVacationMode {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        Identity.VacationMode.ReadWrite,CIPP.Scheduler.ReadWrite
    .SYNOPSIS
        Cancel a Vacation Mode task
    .DESCRIPTION
        Deletes one Vacation Mode scheduled task without running it. Only tasks Vacation Mode created can be removed here.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    # The RowKey of the Vacation Mode task to cancel
    $RowKey = $Request.Body.ID
    if (-not $RowKey) {
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{ Results = 'ID is required.' }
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
        Write-LogMessage -headers $Headers -API $APIName -tenant ($Task.Tenant ?? 'Global') -message "Could not cancel vacation mode task $RowKey : $($_.Exception.Message)" -Sev $Sev -LogData (Get-CippException -Exception $_)
        return ([HttpResponseContext]@{
                StatusCode = $StatusCode
                Body       = @{ Results = $_.Exception.Message }
            })
    }

    $ForwardRequest = @{
        Params  = $Request.Params
        Headers = $Headers
        Query   = @{ id = $RowKey }
        Body    = @{}
    }
    return Invoke-RemoveScheduledItem -Request $ForwardRequest -TriggerMetadata $TriggerMetadata
}
