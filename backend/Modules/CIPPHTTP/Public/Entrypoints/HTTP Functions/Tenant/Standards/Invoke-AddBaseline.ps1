function Invoke-AddBaseline {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Tenant.Baselines.ReadWrite
    .DESCRIPTION
        Creates or updates a baseline. There is no baseline blob: the Baselines
        delta rows (design doc §4.1) are the editable source of truth for every standard's
        configuration, and the BaselineRollouts row (§12.2) holds the baseline-level data -
        name, description, exclusions, alert destinations, and the ordered stage definitions.
        Baselines are reconstructed from those rows on read. The actual write lives in
        New-CIPPBaseline, shared with the community-repo import. With managedRequestId the
        save creates the baseline CyberDrain delivered for that custom request.
        With saveAsPending, or whenever the baseline requires a second approver, the change is
        stored as a pending revision: pilot tenants run it, everyone else keeps the approved
        revision until it is promoted.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Stages = @($Request.Body.stages)
    $StagesWithoutConditions = @(for ($i = 1; $i -lt $Stages.Count; $i++) {
            $Conditions = @(@($Stages[$i].conditions) + @($Stages[$i].conditionGroups.conditions)).Where({ $_.type })
            if ($Conditions.Count -eq 0) { "Stage $($i + 1) ($($Stages[$i].name))" }
        })
    if ($StagesWithoutConditions.Count -gt 0) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = "Every stage after the first needs at least one graduation condition. Add one to $($StagesWithoutConditions -join ', ')." } })
    }
    try {
        # Optional. Pushes the saved baseline to a GitHub template repository after the save: FullName is
        # the repository (owner/repo), Message is the commit message. Not stored on the baseline.
        $GitHubPush = $Request.Body.GitHub
        if ($Request.Body.PSObject.Properties.Name -contains 'GitHub') {
            $Request.Body.PSObject.Properties.Remove('GitHub')
        }
        # Optional. Saving the baseline CyberDrain delivered for a custom managed baseline request:
        # the request it came from and the version the editor loaded. Not stored on the baseline.
        $ManagedRequestId = "$($Request.Body.managedRequestId)"
        $ManagedVersion = "$($Request.Body.managedVersion)"
        # Optional. Save the change as a pending revision that runs on the pilot tenants only, until it is promoted.
        $SaveAsPending = [bool]$Request.Body.saveAsPending
        foreach ($Name in @('managedRequestId', 'managedVersion', 'saveAsPending')) {
            if ($Request.Body.PSObject.Properties.Name -contains $Name) { $Request.Body.PSObject.Properties.Remove($Name) }
        }

        $User = ([System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($Request.Headers.'x-ms-client-principal')) | ConvertFrom-Json).userDetails

        $ExistingAssignments = if ($Request.Body.GUID) { (Get-CIPPBaseline -ID $Request.Body.GUID | Select-Object -First 1).assignments }
        $OutOfScope = @(Get-CIPPBaselineOutOfScopeAssignment -Assignments @($Request.Body.assignedTenants; $ExistingAssignments) | Select-Object -Unique)
        # Both the saved assignments and the new ones must be in scope, or an edit could pull tenants out of someone else's baseline.
        if ($OutOfScope.Count -gt 0) {
            return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::Forbidden; Body = @{ Results = "Your role can't save this baseline, because it is assigned to tenants outside your access: $($OutOfScope -join ', ')." } })
        }

        # A synced baseline saved with no GitHub block is a local edit not yet in the repo -
        # flag it now. When a GitHub block is sent, leave the flag alone here; it is cleared
        # after the push succeeds below, so a failed push leaves it true.
        $ExistingHasSource = $false
        $ExistingRollout = $null
        $RolloutTable = Get-CIPPTable -TableName BaselineRollouts
        if ($Request.Body.GUID) {
            $SafeGuid = ConvertTo-CIPPODataFilterValue -Value $Request.Body.GUID
            $ExistingRollout = Get-CIPPAzDataTableEntity @RolloutTable -Filter "PartitionKey eq 'rollout' and RowKey eq '$SafeGuid'" | Select-Object -First 1
            $ExistingHasSource = Test-CIPPRepoSource -Source $ExistingRollout.Source
        }

        $GlobalApproval = (Get-CIPPBaselineApprovalPolicy).requireApproval
        $Now = [int64]([datetimeoffset]::UtcNow.ToUnixTimeSeconds())
        $ExistingUpdatedAt = if ($ExistingRollout.updatedAt -is [System.DateTimeOffset]) { $ExistingRollout.updatedAt.ToUnixTimeSeconds() } else { [int64]($ExistingRollout.updatedAt ?? 0) }
        # An existing baseline that requires approval only changes through a pending revision. A new
        # baseline under the global rule is created with no standards, so it runs nowhere until approved.
        $ApprovalRequired = [bool]$GlobalApproval -or [bool]$ExistingRollout.requireApproval
        $Pending = ($ExistingRollout -and ($SaveAsPending -or $ApprovalRequired)) -or (-not $ExistingRollout -and $GlobalApproval -and -not $ManagedRequestId)

        if ($Pending) {
            if (-not $ExistingRollout) {
                $Request.Body | Add-Member -NotePropertyName GUID -NotePropertyValue (New-Guid).Guid -Force
                $Placeholder = $Request.Body | ConvertTo-Json -Depth 100 | ConvertFrom-Json -Depth 100
                foreach ($Stage in @($Placeholder.stages)) { $Stage.standards = @() }
                $Placeholder | Add-Member -NotePropertyName pilotTenants -NotePropertyValue @() -Force
                $null = New-CIPPBaseline -Baseline $Placeholder -User $User
                $ExistingUpdatedAt = $Now
            }
            if ($Request.Body.PSObject.Properties.Name -contains 'GitHub') { $Request.Body.PSObject.Properties.Remove('GitHub') }
            $GitHubPush = $null
            Add-CIPPAzDataTableEntity @RolloutTable -Force -Entity @{
                PartitionKey     = 'pending'
                RowKey           = "$($Request.Body.GUID)"
                Payload          = [string](ConvertTo-Json -Compress -Depth 100 -InputObject $Request.Body)
                proposedBy       = "$User"
                proposedAt       = $Now
                basedOnUpdatedAt = $ExistingUpdatedAt
            }
            $Saved = @{ GUID = "$($Request.Body.GUID)"; DeltaCount = 0 }
            $Gate = if ($ApprovalRequired -or -not $ExistingRollout) { 'It needs approval from a second user before it reaches every assigned tenant.' } else { 'Promote it to reach every assigned tenant.' }
            Write-LogMessage -headers $Request.Headers -API $APIName -tenant 'Global' -message "Proposed a pending revision of baseline $($Request.Body.templateName) ($($Saved.GUID)). Pilot tenants run it until it is promoted. $Gate" -Sev 'Info'
            return ([HttpResponseContext]@{
                    StatusCode = [HttpStatusCode]::OK
                    Body       = [pscustomobject]@{ Results = "Saved as a pending revision. $Gate"; Metadata = @{ id = $Saved.GUID; deltas = 0; pending = $true } }
                })
        }

        if ($ManagedRequestId -and -not $Request.Body.GUID) {
            $Saved = Complete-CIPPManagedBaselineRequest -RequestId $ManagedRequestId -Baseline $Request.Body -Version $ManagedVersion -User $User
        } elseif (-not $GitHubPush.FullName -and $ExistingHasSource) {
            $Saved = New-CIPPBaseline -Baseline $Request.Body -User $User -LocalChanges:$true
        } else {
            $Saved = New-CIPPBaseline -Baseline $Request.Body -User $User
        }

        Write-LogMessage -headers $Request.Headers -API $APIName -message "Baseline $($Request.Body.templateName) ($($Saved.GUID)) saved; $($Saved.DeltaCount) delta rows written." -Sev 'Info'

        # A direct save replaces the approved revision, so a pending revision built on the old one goes.
        $SafeSaved = ConvertTo-CIPPODataFilterValue -Value "$($Saved.GUID)"
        $StalePending = Get-CIPPAzDataTableEntity @RolloutTable -Filter "PartitionKey eq 'pending' and RowKey eq '$SafeSaved'"
        if ($StalePending) {
            Remove-CIPPAzDataTableEntity -Force @RolloutTable -Entity $StalePending
            Write-LogMessage -headers $Request.Headers -API $APIName -tenant 'Global' -message "Discarded the pending revision of baseline $($Request.Body.templateName) ($($Saved.GUID)) proposed by $($StalePending.proposedBy), because $User saved the baseline directly." -Sev 'Info'
        }

        $ResultsMessage = 'Successfully saved the baseline'
        if ($GitHubPush.FullName) {
            try {
                $PushResult = Push-CIPPBaselineToRepo -GUID $Saved.GUID -FullName $GitHubPush.FullName -Message $GitHubPush.Message
                if ($PushResult.state -eq 'success') {
                    $ResultsMessage = "$ResultsMessage. Pushed to $($GitHubPush.FullName)."
                } else {
                    Write-LogMessage -headers $Request.Headers -API $APIName -message "Failed to push baseline $($Saved.GUID) to $($GitHubPush.FullName): $($PushResult.resultText)" -Sev 'Error'
                    $ResultsMessage = "$ResultsMessage. Failed to push to $($GitHubPush.FullName): $($PushResult.resultText)"
                }
            } catch {
                Write-LogMessage -headers $Request.Headers -API $APIName -message "Failed to push baseline $($Saved.GUID) to $($GitHubPush.FullName): $($_.Exception.Message)" -Sev 'Error'
                $ResultsMessage = "$ResultsMessage. Failed to push to $($GitHubPush.FullName): $($_.Exception.Message)"
            }
        }
        $Results = [pscustomobject]@{ Results = $ResultsMessage; Metadata = @{ id = $Saved.GUID; deltas = $Saved.DeltaCount } }
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        Write-LogMessage -headers $Request.Headers -API $APIName -message "Failed to save baseline: $($_.Exception.Message)" -Sev 'Error'
        $Results = [pscustomobject]@{ Results = "Failed to save baseline: $($_.Exception.Message)" }
        $StatusCode = [HttpStatusCode]::InternalServerError
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = $Results
        })
}
