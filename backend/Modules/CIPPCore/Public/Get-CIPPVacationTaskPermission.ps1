function Get-CIPPVacationTaskPermission {
    <#
    .SYNOPSIS
        The permissions that may manage a Vacation Mode scheduled task, or $null when the task is not one.
    .DESCRIPTION
        Vacation Mode tasks are named '<Add|Remove|Create> ... Vacation Mode: ...' and run one of a fixed set of commands.
        Identity.VacationMode.ReadWrite covers the CA exclusion, location alert exclusion and out of office tasks. Mailbox
        permissions, forwarding, group membership and travel policy tasks need the permission that schedules them, and
        CIPP.Scheduler.ReadWrite manages any task. The result is a comma-separated list for Assert-CippTenantAccess.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Task
    )

    if ([string]$Task.Name -notmatch '^(Add|Remove|Create) .+ Vacation Mode: ') { return $null }
    switch ([string]$Task.Command) {
        'Add-CIPPGroupMember' { 'Identity.VacationMode.ReadWrite,CIPP.Scheduler.ReadWrite' }
        'Remove-CIPPGroupMember' { 'Identity.VacationMode.ReadWrite,CIPP.Scheduler.ReadWrite' }
        'Set-CIPPAuditLogUserExclusion' { 'Identity.VacationMode.ReadWrite,CIPP.Scheduler.ReadWrite' }
        'Set-CIPPVacationOOO' { 'Identity.VacationMode.ReadWrite,CIPP.Scheduler.ReadWrite' }
        'Set-CIPPMailboxVacation' { 'Exchange.Mailbox.ReadWrite,CIPP.Scheduler.ReadWrite' }
        'Set-CIPPVacationForwarding' { 'Exchange.Mailbox.ReadWrite,CIPP.Scheduler.ReadWrite' }
        'Set-CIPPVacationGroupMembership' { 'Identity.Group.ReadWrite,CIPP.Scheduler.ReadWrite' }
        'New-CIPPTravelPolicy' { 'Tenant.ConditionalAccess.ReadWrite,CIPP.Scheduler.ReadWrite' }
        'Remove-CIPPTravelPolicy' { 'Tenant.ConditionalAccess.ReadWrite,CIPP.Scheduler.ReadWrite' }
        default { $null }
    }
}
