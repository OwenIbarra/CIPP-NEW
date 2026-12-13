function Invoke-ExecBaselineRevision {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        Tenant.Baselines.ReadWrite
    .SYNOPSIS
        Promote or discard a baseline's pending revision
    .DESCRIPTION
        Promote sends a baseline's pending revision to every assigned tenant, for baselines that do
        not require a second approver (those are promoted with ExecApproveBaselineRevision).
        Discard drops the pending revision, so the pilot tenants go back to the approved revision.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    # The baseline's GUID.
    $ID = $Request.Body.ID
    # Promote or Discard.
    $Action = $Request.Body.Action
    if (-not $ID) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'ID is required.' } })
    }
    if ($Action -notin @('Promote', 'Discard')) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'Action must be Promote or Discard.' } })
    }

    try {
        $User = ([System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($Headers.'x-ms-client-principal')) | ConvertFrom-Json).userDetails
        $Baseline = Get-CIPPBaseline -ID $ID | Select-Object -First 1
        if (-not $Baseline) { throw [System.Management.Automation.ItemNotFoundException]::new("No baseline found with ID $ID.") }
        if (-not $Baseline.pendingRevision) { throw [System.Management.Automation.ItemNotFoundException]::new("$($Baseline.templateName) has no pending revision.") }
        $OutOfScope = @(Get-CIPPBaselineOutOfScopeAssignment -Assignments @($Baseline.assignments; $Baseline.pendingRevision.template.assignments) | Select-Object -Unique)
        if ($OutOfScope.Count -gt 0) {
            Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message "Refused to $($Action.ToLower()) the pending revision of baseline $($Baseline.templateName): $User has no access to $($OutOfScope -join ', ')." -Sev 'Warning'
            return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::Forbidden; Body = @{ Results = "Your role can't change $($Baseline.templateName), because it is assigned to tenants outside your access: $($OutOfScope -join ', ')." } })
        }

        if ($Action -eq 'Promote') {
            if ($Baseline.approvalRequired) {
                Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message "Refused to promote the pending revision of baseline $($Baseline.templateName) for $($User): it needs a second approver." -Sev 'Warning'
                return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::Forbidden; Body = @{ Results = "$($Baseline.templateName) needs approval from a second user before it reaches every tenant. Ask someone with the Baseline Approval permission to approve it." } })
            }
            $Result = (Publish-CIPPBaselineRevision -GUID $ID -User $User -Headers $Headers).Message
        } else {
            $RolloutTable = Get-CippTable -tablename 'BaselineRollouts'
            $SafeID = ConvertTo-CIPPODataFilterValue -Value $ID
            $Pending = Get-CIPPAzDataTableEntity @RolloutTable -Filter "PartitionKey eq 'pending' and RowKey eq '$SafeID'"
            Remove-CIPPAzDataTableEntity -Force @RolloutTable -Entity $Pending
            $Result = "Discarded the pending revision of baseline $($Baseline.templateName) proposed by $($Baseline.pendingRevision.proposedBy). Pilot tenants go back to the approved revision on the next run."
            Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message "$Result Discarded by $User." -Sev 'Info'
        }
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
        $Result = "Failed to $($Action.ToLower()) the pending revision: $($_.Exception.Message)"
        Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message $Result -Sev $(if ([int]$StatusCode -ge 500) { 'Error' } else { 'Warning' }) -LogData (Get-CippException -Exception $_)
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = $Result }
        })
}
