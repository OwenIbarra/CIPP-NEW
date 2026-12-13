function Invoke-ListVacationMode {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant,TenantGroup
    .ROLE
        Identity.VacationMode.Read,CIPP.Scheduler.Read
    .SYNOPSIS
        List Vacation Mode schedules
    .DESCRIPTION
        Lists the scheduled tasks Vacation Mode created (CA exclusions, location alert exclusions, out of office, mailbox permissions, forwarding, group membership and travel policies) with their state and schedule. Other scheduled tasks are not returned.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $ForwardRequest = @{
        Params  = $Request.Params
        Headers = $Request.Headers
        Query   = @{
            tenantFilter = $Request.Query.tenantFilter
            tenantGroup  = $Request.Query.tenantGroup
            # Only tasks in these states, comma-separated (e.g. 'Planned' or 'Planned,Running').
            TaskState    = $Request.Query.TaskState
            # Only tasks whose Reference contains this text, case-insensitive (e.g. a ticket number).
            Reference    = $Request.Query.Reference
            SearchTitle  = '*Vacation Mode:*'
        }
        Body    = @{}
    }
    $Response = Invoke-ListScheduledItems -Request $ForwardRequest -TriggerMetadata $TriggerMetadata
    if ($Response.StatusCode -eq [HttpStatusCode]::OK) {
        $Response.Body = @(foreach ($Task in $Response.Body) { if (Get-CIPPVacationTaskPermission -Task $Task) { $Task } })
    }
    return $Response
}
