function Invoke-ListBaselineApprovalPolicy {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        Tenant.Baselines.Read
    .SYNOPSIS
        Baseline approval policy
    .DESCRIPTION
        Returns whether every baseline change needs a second user's approval before it reaches all
        assigned tenants. Baselines can also require approval individually.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    try {
        $Body = Get-CIPPBaselineApprovalPolicy
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $Body = @{ Results = "Failed to read the baseline approval policy: $($_.Exception.Message)" }
        $StatusCode = [HttpStatusCode]::InternalServerError
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = $Body
        })
}
