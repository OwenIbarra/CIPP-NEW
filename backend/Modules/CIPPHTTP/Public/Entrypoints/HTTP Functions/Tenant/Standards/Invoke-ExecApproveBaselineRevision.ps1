function Invoke-ExecApproveBaselineRevision {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        Tenant.BaselineApproval.ReadWrite
    .SYNOPSIS
        Approve and promote a baseline's pending revision
    .DESCRIPTION
        The second-approver step of a staged baseline rollout: promotes a baseline's pending
        revision to every assigned tenant. The approver must be a different user from the one who
        proposed the revision. Who proposed and who approved it, and when, go to the logbook.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    # The baseline's GUID.
    $ID = $Request.Body.ID
    if (-not $ID) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'ID is required.' } })
    }

    try {
        $User = ([System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($Headers.'x-ms-client-principal')) | ConvertFrom-Json).userDetails
        $Baseline = Get-CIPPBaseline -ID $ID | Select-Object -First 1
        if (-not $Baseline) { throw [System.Management.Automation.ItemNotFoundException]::new("No baseline found with ID $ID.") }
        if (-not $Baseline.pendingRevision) { throw [System.Management.Automation.ItemNotFoundException]::new("$($Baseline.templateName) has no pending revision.") }
        $ProposedBy = "$($Baseline.pendingRevision.proposedBy)"
        if (-not $User -or $User -eq $ProposedBy) {
            Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message "Refused $User's approval of the pending revision of baseline $($Baseline.templateName): they proposed it." -Sev 'Warning'
            return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::Forbidden; Body = @{ Results = "You proposed this revision of $($Baseline.templateName), so a different user has to approve it." } })
        }
        $OutOfScope = @(Get-CIPPBaselineOutOfScopeAssignment -Assignments @($Baseline.assignments; $Baseline.pendingRevision.template.assignments) | Select-Object -Unique)
        if ($OutOfScope.Count -gt 0) {
            Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message "Refused $User's approval of the pending revision of baseline $($Baseline.templateName): no access to $($OutOfScope -join ', ')." -Sev 'Warning'
            return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::Forbidden; Body = @{ Results = "Your role can't approve $($Baseline.templateName), because it is assigned to tenants outside your access: $($OutOfScope -join ', ')." } })
        }
        $Result = (Publish-CIPPBaselineRevision -GUID $ID -User $User -Approved -Headers $Headers).Message
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
        $Result = "Failed to approve the pending revision: $($_.Exception.Message)"
        Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message $Result -Sev $(if ([int]$StatusCode -ge 500) { 'Error' } else { 'Warning' }) -LogData (Get-CippException -Exception $_)
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = $Result }
        })
}
