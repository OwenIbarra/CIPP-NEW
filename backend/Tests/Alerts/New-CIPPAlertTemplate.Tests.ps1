BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $script:SavedRoot = $env:CIPPRootPath
    $env:CIPPRootPath = $RepoRoot

    function Get-CIPPMicrosoftFirstPartyApp { param($AppId) }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/New-CIPPAlertTemplate.ps1')
}

AfterAll {
    $env:CIPPRootPath = $script:SavedRoot
}

Describe 'New-CIPPAlertTemplate audit log alerts' {
    It 'keeps the changed properties, the actions taken and the location for <_>' -ForEach 'Add service principal.', 'Remove service principal.' {
        $Properties = @([pscustomobject]@{ Name = 'AccountEnabled'; NewValue = '[true]'; OldValue = '[]' })
        $Data = [pscustomobject]@{
            Operation              = $_
            ObjectId               = 'Contoso App'
            UserId                 = 'admin@contoso.com'
            ModifiedProperties     = $Properties
            CIPPModifiedProperties = ConvertTo-Json -InputObject $Properties -Compress
            CIPPLocationInfo       = '{"CountryOrRegion":"NL","City":"Amsterdam"}'
        }

        $Result = New-CIPPAlertTemplate -Format 'json' -Data $Data -ActionResults 'Disabled admin@contoso.com' -CIPPURL 'https://cipp.example' -Tenant 'contoso.onmicrosoft.com'

        $Result.html | Should -BeLike 'Contoso App has been * by admin@contoso.com.*<td>AccountEnabled</td>*actions have been taken: Disabled admin@contoso.com*<td>Amsterdam</td>*'
    }
}

Describe 'New-CIPPAlertTemplate baseline alert titles (issue #1489)' {
    BeforeAll {
        $script:Alert = {
            param($Event, $Title)
            [pscustomobject]@{ Event = $Event; Standard = 'DisableInactiveApps'; Label = 'Disable inactive enterprise apps'; AlertTitle = $Title; Baseline = 'Security'; Stage = '1'; Differences = @(); ConflictWith = @() }
        }
    }

    It 'falls back to the standard label when no title is set' {
        $Result = New-CIPPAlertTemplate -Format 'html' -InputObject 'baseline' -Data @(& $script:Alert 'Drift' '') -Tenant 'northwind.example'

        $Result.title | Should -Be 'northwind.example - Baseline change detected: Disable inactive enterprise apps'
    }

    It 'falls back when the title is only whitespace' {
        $Result = New-CIPPAlertTemplate -Format 'html' -InputObject 'baseline' -Data @(& $script:Alert 'Drift' '   ') -Tenant 'northwind.example'

        $Result.title | Should -Be 'northwind.example - Baseline change detected: Disable inactive enterprise apps'
    }

    It 'uses the custom title for a deviation' {
        $Result = New-CIPPAlertTemplate -Format 'html' -InputObject 'baseline' -Data @(& $script:Alert 'Drift' 'Enterprise apps not used in 365 days') -Tenant 'northwind.example'

        $Result.title | Should -Be 'northwind.example - Enterprise apps not used in 365 days'
        $Result.htmlcontent | Should -BeLike '*<strong>Enterprise apps not used in 365 days</strong>*Disable inactive enterprise apps &#183; Security*<h3*>Enterprise apps not used in 365 days</h3>*'
    }

    It 'keeps the event wording around the custom title for <_>' -ForEach 'Remediated', 'Conflict' {
        $Result = New-CIPPAlertTemplate -Format 'html' -InputObject 'baseline' -Data @(& $script:Alert $_ 'Apps not used') -Tenant 'northwind.example'

        $Result.title | Should -BeLike 'northwind.example - Baseline*Apps not used'
        $Result.title | Should -Not -BeLike '*Disable inactive enterprise apps*'
    }

    It 'keeps the summary title when several alerts ship together' {
        $Result = New-CIPPAlertTemplate -Format 'html' -InputObject 'baseline' -Data @((& $script:Alert 'Drift' 'Apps not used'), (& $script:Alert 'Drift' '')) -Tenant 'northwind.example'

        $Result.title | Should -Be 'northwind.example - Baseline: 2 need review'
    }
}

