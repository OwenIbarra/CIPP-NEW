function Invoke-ExecBaselineApprovalPolicy {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        CIPP.AppSettings.ReadWrite
    .SYNOPSIS
        Set the baseline approval policy
    .DESCRIPTION
        Turns on or off the instance-wide rule that every baseline change is saved as a pending
        revision and needs a second user's approval before it reaches all assigned tenants.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    # Whether every baseline change needs a second approver.
    $RequireApproval = $Request.Body.requireApproval
    if ($RequireApproval -isnot [bool]) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'requireApproval must be true or false.' } })
    }

    try {
        $Table = Get-CIPPTable -TableName Config
        Add-CIPPAzDataTableEntity @Table -Force -Entity @{
            PartitionKey    = 'BaselineApproval'
            RowKey          = 'Settings'
            requireApproval = [bool]$RequireApproval
        }
        $Result = if ($RequireApproval) {
            'Baseline changes now need approval from a second user before they reach every assigned tenant.'
        } else {
            'Baseline changes no longer need a second approver, except on baselines that require one themselves.'
        }
        Write-LogMessage -headers $Request.Headers -API $Request.Params.CIPPEndpoint -tenant 'Global' -message $Result -Sev 'Info'
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $Result = "Failed to save the baseline approval policy: $($_.Exception.Message)"
        Write-LogMessage -headers $Request.Headers -API $Request.Params.CIPPEndpoint -tenant 'Global' -message $Result -Sev 'Error' -LogData (Get-CippException -Exception $_)
        $StatusCode = [HttpStatusCode]::InternalServerError
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = $Result }
        })
}
