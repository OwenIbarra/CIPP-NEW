function Publish-CIPPBaselineRevision {
    <#
    .SYNOPSIS
        Promotes a baseline's pending revision to every assigned tenant.
    .DESCRIPTION
        The pending revision is the editor payload saved by AddBaseline. Promoting passes it
        through New-CIPPBaseline, the normal save path, so deltas, resolved rows and stage
        progress change exactly as a direct save would, then removes the pending row. Who
        proposed and who approved it are kept on the baseline and written to the logbook.
        Permission and second-approver checks belong to the calling endpoint.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        $GUID,
        # The user promoting the revision. Recorded as the approver when Approved is set.
        $User,
        [switch]$Approved,
        $Headers
    )

    $RolloutTable = Get-CippTable -tablename 'BaselineRollouts'
    $SafeGuid = ConvertTo-CIPPODataFilterValue -Value $GUID
    $Pending = Get-CIPPAzDataTableEntity @RolloutTable -Filter "PartitionKey eq 'pending' and RowKey eq '$SafeGuid'"
    if (-not $Pending) {
        throw [System.Management.Automation.ItemNotFoundException]::new("Baseline $GUID has no pending revision.")
    }
    $Existing = Get-CIPPAzDataTableEntity @RolloutTable -Filter "PartitionKey eq 'rollout' and RowKey eq '$SafeGuid'"

    $Payload = $Pending.Payload | ConvertFrom-Json -Depth 100 -ErrorAction Stop
    $Payload | Add-Member -NotePropertyName GUID -NotePropertyValue "$GUID" -Force
    $Now = [int64]([datetimeoffset]::UtcNow.ToUnixTimeSeconds())
    $Revision = @{
        ProposedBy = "$($Pending.proposedBy)"
        ApprovedBy = $(if ($Approved) { "$User" } else { '' })
        ApprovedAt = $Now
    }
    $SaveParams = @{ Baseline = $Payload; User = "$($Pending.proposedBy)"; Revision = $Revision }
    # A promoted revision is a local edit of a repo-synced baseline, same as a direct editor save.
    if (Test-CIPPRepoSource -Source $Existing.Source) { $SaveParams.LocalChanges = $true }
    $Saved = New-CIPPBaseline @SaveParams
    Remove-CIPPAzDataTableEntity -Force @RolloutTable -Entity $Pending

    $ProposedAt = [datetimeoffset]::FromUnixTimeSeconds([int64]($Pending.proposedAt ?? $Now)).ToString('u')
    $Message = if ($Approved) {
        "Approved and promoted the pending revision of baseline $($Payload.templateName) ($GUID) to all assigned tenants. Proposed by $($Pending.proposedBy) at $ProposedAt, approved by $User."
    } else {
        "Promoted the pending revision of baseline $($Payload.templateName) ($GUID) to all assigned tenants without a second approver. Proposed by $($Pending.proposedBy) at $ProposedAt, promoted by $User."
    }
    Write-LogMessage -headers $Headers -API 'Baselines' -tenant 'Global' -message $Message -Sev 'Info'

    @{ GUID = $Saved.GUID; DeltaCount = $Saved.DeltaCount; Message = $Message; TemplateName = "$($Payload.templateName)" }
}
