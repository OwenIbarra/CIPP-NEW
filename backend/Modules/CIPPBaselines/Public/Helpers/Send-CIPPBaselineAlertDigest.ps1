function Send-CIPPBaselineAlertDigest {
    <#
    .SYNOPSIS
        Ships all queued baseline alerts as one notification per tenant.
    .DESCRIPTION
       
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param()

    try {
        $Table = Get-CippTable -tablename 'BaselineAlertQueue'
        $Queued = @(Get-CIPPAzDataTableEntity @Table)
        if ($Queued.Count -eq 0) { return }

        $ConfigTable = Get-CIPPTable -TableName SchedulerConfig
        $Config = [pscustomobject](Get-CIPPAzDataTableEntity @ConfigTable -Filter "RowKey eq 'CippNotifications' and PartitionKey eq 'CippNotifications'")

        $CippConfigTable = Get-CippTable -tablename Config
        $CippConfig = Get-CIPPAzDataTableEntity @CippConfigTable -Filter "PartitionKey eq 'InstanceProperties' and RowKey eq 'CIPPURL'"
        $CIPPURL = 'https://{0}' -f $CippConfig.Value

        foreach ($TenantGroup in ($Queued | Group-Object -Property PartitionKey)) {
            $TenantFilter = $TenantGroup.Name

            # Every finished orchestration runs this digest, often at the same moment: a row
            # belongs to whichever caller deletes it first, so no two digests send it. The
            # plain cmdlet, because the large-entity delete treats an already-deleted row as success.
            $Claimed = @(foreach ($Row in $TenantGroup.Group) {
                    try {
                        Remove-AzDataTableEntity @Table -Entity $Row -ErrorAction Stop
                        $Row
                    } catch {
                        Write-Information "Baseline alert $($Row.RowKey) for $TenantFilter already claimed: $($_.Exception.Message)"
                    }
                })
            if ($Claimed.Count -eq 0) { continue }

            # Newest event wins when the same (standard, event) queued twice across runs.
            $Rows = @($Claimed | Sort-Object -Property Timestamp -Descending |
                Group-Object -Property { '{0}|{1}' -f $_.Standard, $_.Event } |
                ForEach-Object { $_.Group[0] })

            # A baseline with its own destinations or channels ships separately from the
            # default channels, and an item with a custom title gets its own alert so the
            # title reaches the ticket and subject line instead of a combined summary.
            foreach ($DestinationGroup in ($Rows | Group-Object -Property { '{0}|{1}|{2}|{3}' -f $_.AlertEmails, $_.AlertWebhookUrl, $_.AlertChannels, "$($_.AlertTitle)".Trim() })) {
                $GroupRows = @($DestinationGroup.Group)
                $AlertEmails = "$($GroupRows[0].AlertEmails)"
                $AlertWebhookUrl = "$($GroupRows[0].AlertWebhookUrl)"
                $Channels = @("$($GroupRows[0].AlertChannels)" -split ',').Where({ $_ })

                # No channels chosen keeps the original routing: a baseline's own email or
                # webhook replaces the default channels and skips the PSA.
                if ($Channels.Count -eq 0) {
                    $HasOverride = -not ([string]::IsNullOrWhiteSpace($AlertEmails) -and [string]::IsNullOrWhiteSpace($AlertWebhookUrl))
                    $SendEmail = -not $HasOverride -or -not [string]::IsNullOrWhiteSpace($AlertEmails)
                    $SendWebhook = -not $HasOverride -or -not [string]::IsNullOrWhiteSpace($AlertWebhookUrl)
                    $SendPsa = -not $HasOverride
                } else {
                    $SendEmail = $Channels -contains 'email'
                    $SendWebhook = $Channels -contains 'webhook'
                    $SendPsa = $Channels -contains 'psa'
                }

                $Alerts = @($GroupRows | ForEach-Object {
                        [PSCustomObject]@{
                            Event        = $_.Event
                            Standard     = $_.Standard
                            Label        = $_.Label
                            AlertTitle   = "$($_.AlertTitle)"
                            Description  = $_.Description
                            Category     = $_.Category
                            Baseline     = $_.Baseline
                            Stage        = $_.Stage
                            Differences  = @($_.Differences | ConvertFrom-Json -ErrorAction SilentlyContinue)
                            ConflictWith = @(@("$($_.ConflictWith)" -split ', ').Where({ $_ }))
                            RunId        = $_.RunId
                        }
                    })

                $EmailTemplate = New-CIPPAlertTemplate -Format 'html' -InputObject 'baseline' -Data $Alerts -CIPPURL $CIPPURL -Tenant $TenantFilter
                $Title = $EmailTemplate.title

                if ($SendEmail) {
                    $null = Send-CIPPAlert -Type 'email' -Title $Title -HTMLContent $EmailTemplate.htmlcontent -TenantFilter $TenantFilter -altEmail $AlertEmails -APIName 'Baselines'
                }
                if ($SendWebhook) {
                    $WebhookData = [PSCustomObject]@{
                        Title           = $Title
                        Tenant          = $TenantFilter
                        DriftCount      = @($Alerts.Where({ $_.Event -eq 'Drift' })).Count
                        RemediatedCount = @($Alerts.Where({ $_.Event -eq 'Remediated' })).Count
                        ConflictCount   = @($Alerts.Where({ $_.Event -eq 'Conflict' })).Count
                        Standards       = @($Alerts | Select-Object Event, Standard, Label, AlertTitle, Category, Baseline, Stage, Differences, ConflictWith, RunId)
                    } | ConvertTo-Json -Depth 10 -Compress
                    $null = Send-CIPPAlert -Type 'webhook' -Title $Title -JSONContent $WebhookData -TenantFilter $TenantFilter -altWebhook $AlertWebhookUrl `
                        -APIName 'Baselines' -SchemaSource 'Baseline Alert' -InvokingCommand 'Invoke-CIPPBaselineStandard' `
                        -UseStandardizedSchema:$([boolean]$Config.UseStandardizedSchema)
                }
                # Gate here so Send-CIPPAlert's skip warning only fires for deliveries someone asked for.
                if ($SendPsa -and $Config.sendtoIntegration) {
                    # PSA tickets get the style-free fragment: Halo stores the full email's
                    # <style> block but never applies it, which strips the tables bare.
                    $PsaTemplate = New-CIPPAlertTemplate -Format 'psa' -InputObject 'baseline' -Data $Alerts -CIPPURL $CIPPURL -Tenant $TenantFilter
                    $null = Send-CIPPAlert -Type 'psa' -Title $Title -HTMLContent $PsaTemplate.htmlcontent -TenantFilter $TenantFilter -APIName 'Baselines'
                }
            }

            Write-LogMessage -API 'Baselines' -tenant $TenantFilter -message "Sent baseline alert digest: $($Rows.Count) event$(if ($Rows.Count -ne 1) { 's' })" -Sev 'Info'
        }
    } catch {
        Write-LogMessage -API 'Baselines' -message "Baseline alert digest failed: $($_.Exception.Message)" -Sev 'Error'
    }
}
