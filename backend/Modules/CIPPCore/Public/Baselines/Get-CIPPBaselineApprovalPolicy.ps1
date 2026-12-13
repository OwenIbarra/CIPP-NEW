function Get-CIPPBaselineApprovalPolicy {
    <#
    .SYNOPSIS
        The instance-wide rule for promoting baseline revisions.
    .DESCRIPTION
        requireApproval on means every baseline change is saved as a pending revision and needs a
        second user to approve it before it reaches every assigned tenant. Off by default.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param()

    $Table = Get-CIPPTable -TableName Config
    $Settings = Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq 'BaselineApproval' and RowKey eq 'Settings'"
    [PSCustomObject]@{
        requireApproval = [bool]$Settings.requireApproval
    }
}
