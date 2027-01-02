<#
.SYNOPSIS
    Makes the staging site, and what Octopus Deploy needs to put each version there.

.DESCRIPTION
    Sign in first with az login. Every step looks at what is there already, so running it again only adds
    what is missing. It removes nothing, and leaves the live site alone unless you say -Live.

    It asks for a key of your Octopus account, made under your name > Profile > My API Keys. It is used while this runs and
    kept nowhere, so let it end after a day.

    Afterwards Buildkite signs in to Octopus with a token of the running job, and only a build of main can. Octopus signs in
    to Azure the same way, and may change the staging site, nothing else.

    The one stored secret is a token of GitHub, with which Octopus adds images to GitHub's registry. It asks for it once, and
    Octopus keeps it and shows it to nobody. Make a classic token with the scope write:packages and no other:
    https://github.com/settings/tokens/new?scopes=write:packages&description=Folium%20images%20from%20Octopus

    With -Live it does the same for the live site, with a sign-in of its own that may change only that site. The live
    site keeps its version until the next release.

    In Azure this makes a second small site that sleeps while nobody asks for it, and its own storage with one drawn album.

.EXAMPLE
    ./web/infra/octopus.ps1 -Server https://NAME.octopus.app

.EXAMPLE
    ./web/infra/octopus.ps1 -Server https://NAME.octopus.app -Live

.EXAMPLE
    # Asks for a new token of GitHub, because the old one has ended.
    ./web/infra/octopus.ps1 -Server https://NAME.octopus.app -Live -NewImageKey
#>
#Requires -Version 7.3
[CmdletBinding(PositionalBinding = $false)]
param(
    [Parameter(Mandatory)] [uri] $Server,
    [string] $ResourceGroup = 'rg-folium-staging',
    [string] $App = 'ca-folium-staging',

    # Holds the images of all versions, which anybody may fetch. It costs nothing.
    [string] $Images = 'ghcr.io/munkycdev',
    [switch] $NewImageKey,

    # Octopus puts each version on the live site too, as soon as the staging site has passed.
    [switch] $Live,
    [string] $LiveGroup = 'rg-folium',
    [string] $LiveApp = 'ca-folium-web',
    [string] $LiveAddress = 'https://folium.munkyc.dev',
    # A photo of its test album, a code that opens it, and one that was taken back. Not secret: the photos are in the public domain.
    [string] $LiveAlbum = 'ijtvmcqmsfrbsj36m92sv87peaf5882x/rezbp3wcq8my5we69gj56nmkgafvkx35 OLYMPIC-W3QB-WPW3-QRJN OLYMPIC-BDDY-SKDV-77VM',

    # Whose jobs on main may make a release.
    [string] $Pipeline = 'organization:munkyc:pipeline:folium',

    # The key of the drawn album stays here, because only it can say more about the album.
    [string] $AlbumFolder = (Join-Path $HOME '.folium-staging')
)

. "$PSScriptRoot/azure.ps1"
$url = $Server.GetLeftPart([UriPartial]::Authority)
if ($Server.Scheme -ne 'https' -and -not $Server.IsLoopback) { throw 'The address of Octopus has to begin with https://' }
$key = $env:OCTOPUS_API_KEY ? (ConvertTo-SecureString $env:OCTOPUS_API_KEY -AsPlainText) : (Read-Host 'Key of your Octopus account' -AsSecureString)

function Octopus([string] $method, [string] $path, [object] $body) {
    $more = $null -eq $body ? @{} : @{ Body = [Text.Encoding]::UTF8.GetBytes((ConvertTo-Json $body -Depth 12)); ContentType = 'application/json' }
    Invoke-RestMethod -Method $method "$url/api/$path" -Headers @{ 'X-Octopus-ApiKey' = ConvertFrom-SecureString $key -AsPlainText } @more
}
# The one with this name, or a new one. With -Renew the one that is there gets what this script says now.
function Need([string] $kind, [string] $name, [Collections.IDictionary] $more = @{}, [string] $by = 'Name', [switch] $Renew) {
    $there = @(Octopus GET "$kind/all") | ForEach-Object { $_ } | Where-Object $by -eq $name | Select-Object -First 1
    if ($there -and $Renew) {
        foreach ($one in $more.GetEnumerator()) { $there | Add-Member -Force -NotePropertyName $one.Key -NotePropertyValue $one.Value }
        return Octopus PUT "$kind/$($there.Id)" $there
    }
    if ($there) { return $there }
    Write-Host "  new: $name"
    if ($kind.StartsWith("$in/")) { $more.SpaceId = $in }
    Octopus POST $kind (@{ $by = $name } + $more)
}

# The token, if it can add images and do nothing else with the account.
function Read-ImageKey {
    $given = (Read-Host "  Token of GitHub with write:packages (it is not shown)" -MaskInput).Trim()
    $scopes = (Invoke-WebRequest 'https://api.github.com/' -Headers @{ Authorization = "Bearer $given" }).Headers['X-OAuth-Scopes'] -split ',\s*' | Where-Object { $_ }
    if ('write:packages' -notin $scopes -or @($scopes | Where-Object { $_ -notin 'write:packages', 'read:packages' })) {
        throw "This token may do: $($scopes -join ', '). It has to be a classic one with write:packages and nothing else. Delete it at GitHub and make another."
    }
    $given
}

Step 'Octopus'
$in = 'Spaces-1' # the first one of every Octopus, which .buildkite/release.sh expects too
$found = Octopus GET "spaces/$in"
$issuer = (Invoke-RestMethod "$url/.well-known/openid-configuration").issuer
Write-Host "  $url, space $($found.Name)"
$before = @(Octopus GET "$in/projects/all") | ForEach-Object { $_ } | Where-Object Name -eq 'Folium site'
$had = $before ? @((Octopus GET "$in/projects/$($before.Id)/variables").Variables) : @()
# Both sites have to look for an image in the same place.
if (-not $Live -and ($had | Where-Object { $_.Name -eq 'Project.Site' -and $_.Value -eq $LiveAddress })) { throw 'Octopus has the live site already, so run this with -Live.' }
# Before anything changes, because a wrong token ends this.
$imageKey = $NewImageKey -or -not ($had | Where-Object Name -eq 'Project.RegistryKey') ? (Read-ImageKey) : $null

Step 'The staging site'
$repository = Resolve-Path "$PSScriptRoot/../.."
& "$PSScriptRoot/setup.ps1" -Staging -ResourceGroup $ResourceGroup -App $App -Albums
$site = Find containerapp show -n $App -g $ResourceGroup
$address = "https://$($site.properties.configuration.ingress.fqdn)"

# A real album that every version is asked for. Without one nobody could notice a site that shows albums to everybody.
$probe = Join-Path $AlbumFolder 'probe'
if (-not (Test-Path $probe)) {
    Step 'A drawn album for it'
    New-Item -ItemType Directory -Force $AlbumFolder | Out-Null
    $public = Join-Path $AlbumFolder 'public'
    if (-not (Test-Path $public)) {
        dotnet run "$repository/web/tools/test-album.cs" key $AlbumFolder | Select-Object -Last 1 | Set-Content $public
        foreach ($size in 'small', 'large') { Copy-Item "$repository/crates/folium-domain/src/fixtures/guests/guest.jpg" (Join-Path $AlbumFolder "drawn.$size.jpg") }
    }
    & "$PSScriptRoot/setup.ps1" -Staging -ResourceGroup $ResourceGroup -App $App -Publisher (Get-Content $public)
    # A right that was just granted takes Azure some minutes to know everywhere. Until then the site has no storage and says 503.
    $began = Get-Date
    for ($again = $false; ; Start-Sleep -Seconds 15) {
        try { $answer = (Invoke-WebRequest "$address/a/nobody" -SkipHttpErrorCheck -TimeoutSec 40).StatusCode } catch { $answer = $_.Exception.Message }
        if ($answer -eq 403) { break }
        $waited = ((Get-Date) - $began).TotalMinutes
        if ($waited -ge 15) { throw "The site still can't read its storage after 15 minutes ($answer). Its log says why: az containerapp logs show -n $App -g $ResourceGroup --tail 50" }
        Write-Host "  waiting until the site may read its storage ($answer)"
        if ($waited -ge 5 -and -not $again) {
            # The storage can miss a new role although Azure shows it everywhere. Saving it again with other words passes it on (STATE.md).
            Write-Host '  saving the role again, with the same rights'
            $again = $true
            $given = Find role assignment list --assignee $site.identity.principalId --all | Where-Object roleDefinitionName -like 'Folium albums, *'
            $role = Find role definition list --name $given.roleDefinitionName --scope (Find group show -n $ResourceGroup).id
            $role.description = "Read files and add new ones. Not replace, change or remove any. Saved again $(Get-Date -Format 'yyyy-MM-dd HH:mm')."
            WithJsonFile $role { param($file) az role definition update --role-definition "@$file" -o none }
        }
    }
    dotnet run "$repository/web/tools/test-album.cs" publish $AlbumFolder $address
}
$album = (Get-Content $probe -Raw).Trim()
if ($album.Split(' ').Count -ne 3) { throw "$probe does not hold a photo and two codes." }

if ($Live) {
    $liveSite = Find containerapp show -n $LiveApp -g $LiveGroup
    if (-not $liveSite.identity.principalId) { throw "$LiveApp is not there, or has no storage for albums yet. See setup.ps1." }
}

Step 'What Octopus deploys'
$staging = Need "$in/environments" 'Staging' @{ Description = 'Every version of the site goes here first.' }
$lifecycle = Need "$in/lifecycles" 'Folium site' @{
    Description = 'Staging at once. The live site is not part of it yet (-Live).'
    Phases      = @(@{ Name = 'Staging'; AutomaticDeploymentTargets = @($staging.Id); OptionalDeploymentTargets = @(); MinimumEnvironmentsBeforePromotion = 0; IsOptionalPhase = $false })
}
if ($Live) {
    $second = Need "$in/environments" 'Live' @{ Description = 'folium.munkyc.dev. A version comes here by itself once staging has passed.' }
}
$group = Need "$in/projectgroups" 'Folium'
$project = Need "$in/projects" 'Folium site' @{
    Description = 'Puts folium.munkyc.dev live. Releases come from Buildkite, and carry the image and the scripts that were tested.'
    ProjectGroupId = $group.Id; LifecycleId = $lifecycle.Id; TenantedDeploymentMode = 'Untenanted'
}

$places = @(@{ Name = 'staging'; Environment = $staging; Site = $site; App = $App; Group = $ResourceGroup; Address = $address; Album = $album; Adds = 'yes' })
# Staging has brought the image into the registry by then, so this one does not get the key for it.
if ($Live) { $places += @{ Name = 'live'; Environment = $second; Site = $liveSite; App = $LiveApp; Group = $LiveGroup; Address = $LiveAddress; Album = $LiveAlbum; Adds = 'no' } }
$subscription = Find account show
$wanted = @(foreach ($place in $places) {
        # Only a deployment of this project to this environment. The names are those that Octopus puts into its token.
        $who = Get-Registration "Folium $($place.Name) deploy" $issuer @{
            octopus = "space:$($found.Slug):project:$($project.Slug):environment:$($place.Environment.Slug):type:deployment"
        }
        Grant-Deploy $who.Principal $place.Site.id $place.Site.properties.environmentId | Out-Null
        $account = Need -Renew "$in/accounts" "Azure, $($place.Name) site" @{
            AccountType = 'AzureOidc'; Description = "No secret. May change the $($place.Name) site."
            SubscriptionNumber = $subscription.id; TenantId = $subscription.tenantId; ClientId = $who.Client; Audience = 'api://AzureADTokenExchange'
            DeploymentSubjectKeys = @('space', 'project', 'environment', 'type'); HealthCheckSubjectKeys = @('space', 'account', 'type'); AccountTestSubjectKeys = @('space', 'account', 'type')
            EnvironmentIds = @($place.Environment.Id); TenantedDeploymentParticipation = 'Untenanted'; TenantIds = @(); TenantTags = @()
        }
        $values = [ordered]@{
            'Project.Azure'      = 'What signs in to Azure', $account.Id, 'AzureAccount'
            'Project.App'        = 'The container app', $place.App, 'String'
            'Project.Group'      = 'Its resource group', $place.Group, 'String'
            'Project.Registry'   = 'Where the images are', $Images, 'String'
            'Project.AddsImage'  = 'Whether this environment brings the image into the registry: yes or no. With bad it makes a version that has to go back, to try that', $place.Adds, 'String'
            'Project.Site'       = 'The address that is asked afterwards', $place.Address, 'String'
            'Project.ProbeAlbum' = 'A photo, a code that opens it and one that was taken back. Not secret', $place.Album, 'String'
        }
        foreach ($one in $values.GetEnumerator()) {
            @{ Name = $one.Key; Description = $one.Value[0]; Value = $one.Value[1]; Type = $one.Value[2]; IsSensitive = $false; IsEditable = $true; Scope = @{ Environment = @($place.Environment.Id) } }
        }
    })
$variables = Octopus GET "$in/projects/$($project.Id)/variables"
$others = @($variables.Variables | Where-Object { $there = $_; -not ($wanted | Where-Object { $_.Name -eq $there.Name -and @($there.Scope.Environment) -contains $_.Scope.Environment[0] }) })
# Octopus never gives the key back, and keeps the one it has if it is sent without a value.
if ($imageKey) {
    $others = @($others | Where-Object Name -ne 'Project.RegistryKey')
    $wanted += @{
        Name = 'Project.RegistryKey'; Description = "GitHub's token that adds images, and nothing else"; Value = $imageKey; Type = 'Sensitive'; IsSensitive = $true; IsEditable = $true
        Scope = @{ Environment = @($staging.Id) }
    }
}
$variables.Variables = $others + $wanted
Octopus PUT "$in/projects/$($project.Id)/variables" $variables | Out-Null
if ($imageKey -and ($had | Where-Object { $_.Name -eq 'Project.Registry' -and $_.Value -eq $Images })) {
    # A release keeps the values of the moment it was made, so one that failed with the old token gets the new one too.
    # Not one from before this registry, because its own scripts could not sign in there.
    $newest = @((Octopus GET "$in/projects/$($project.Id)/releases?take=1").Items)[0]
    if ($newest) { Octopus POST "$in/releases/$($newest.Id)/snapshot-variables" @{} | Out-Null }
}

$pool = @(Octopus GET "$in/workerpools/all") | ForEach-Object { $_ } | Where-Object Name -eq 'Hosted Ubuntu'
if (-not $pool) { throw 'This Octopus has no pool Hosted Ubuntu.' }
$process = Octopus GET "$in/projects/$($project.Id)/deploymentprocesses"
$name = 'Put it live, ask it, and go back if an answer is wrong'
$old = @($process.Steps) | Where-Object { $_ }
if ($old | Where-Object Name -ne $name) { throw 'The project has other steps too. Look at them in Octopus before you go on.' }
$process.Steps = @(@{
        Id = $old.Id; Name = $name; Condition = 'Success'; StartTrigger = 'StartAfterPrevious'; PackageRequirement = 'LetOctopusDecide'; Properties = @{}
        Actions = @(@{
                Id = $old.Actions.Id; Name = $name; ActionType = 'Octopus.Script'; WorkerPoolId = $pool.Id; IsDisabled = $false; IsRequired = $true
                Notes = 'Runs octopus.sh of the release, so each version is put live by the script that was tested with it.'
                Environments = @(); ExcludedEnvironments = @(); Channels = @(); TenantTags = @()
                Properties = @{
                    'Octopus.Action.RunOnServer' = 'true'
                    'Octopus.Action.Script.ScriptSource' = 'Package'; 'Octopus.Action.Script.ScriptFileName' = 'octopus.sh'
                    'Octopus.Action.Package.FeedId' = 'feeds-builtin'; 'Octopus.Action.Package.PackageId' = 'folium-site'; 'Octopus.Action.Package.DownloadOnTentacle' = 'False'
                }
                Packages = @(@{ Name = ''; PackageId = 'folium-site'; FeedId = 'feeds-builtin'; AcquisitionLocation = 'Server'; Properties = @{ SelectionMode = 'immediate' } })
            })
    })
Octopus PUT "$in/projects/$($project.Id)/deploymentprocesses" $process | Out-Null
Write-Host "  $url/app#/$in/projects/$($project.Slug)"

Step 'What Buildkite signs in as'
$user = Need 'users' 'folium-buildkite' @{ DisplayName = 'Buildkite, for Folium'; IsService = $true; IsActive = $true } 'Username'
$known = Octopus GET "serviceaccounts/$($user.Id)/oidcidentities/v1?skip=0&take=100"
# Only the step "release" of a build of main.
$subject = "${Pipeline}:ref:refs/heads/main:commit:*:step:release"
# A build can also be started by hand or by another pipeline, with main as its name and any commit. Those don't count.
$identity = @{
    ServiceAccountId = $user.Id; Name = 'The step release on main'; Issuer = 'https://agent.buildkite.com'; Subject = $subject
    ClaimConditions  = @(@{ Claim = 'build_source'; Values = @('webhook') })
}
$there = @($known.OidcIdentities) | Where-Object Name -eq $identity.Name
if ($there) { Octopus PUT "serviceaccounts/$($user.Id)/oidcidentities/$($there.Id)/v1" ($identity + @{ Id = $there.Id }) | Out-Null }
else { Octopus POST "serviceaccounts/$($user.Id)/oidcidentities/create/v1" $identity | Out-Null }
# The roles that Octopus brings along could also edit runbooks or replace a package, so these are its own.
$roles = @(
    @{ Role = Need -Renew 'userroles' 'Folium, add a package' @{ Description = 'Add a new package, never replace one.'; GrantedSystemPermissions = @(); GrantedSpacePermissions = @('FeedView', 'BuiltInFeedPush', 'EnvironmentView', 'LifecycleView') }; Projects = @() }
    @{ Role = Need -Renew 'userroles' 'Folium, make a release' @{ Description = 'Make a release and see how it goes.'; GrantedSystemPermissions = @(); GrantedSpacePermissions = @('ProjectView', 'ProcessView', 'ReleaseView', 'ReleaseCreate', 'DeploymentView', 'TaskView') }; Projects = @($project.Id) }
)
$team = Need "$in/teams" 'Folium releases' @{ Description = 'Buildkite only'; MemberUserIds = @($user.Id); ExternalSecurityGroups = @() }
if (@($team.MemberUserIds) -notcontains $user.Id) { throw "The team $($team.Name) is there already, without $($user.Username). Look at it in Octopus." }
$given = @((Octopus GET "$in/teams/$($team.Id)/scopeduserroles?take=100").Items)
foreach ($one in $roles) {
    if ($given.UserRoleId -contains $one.Role.Id) { continue }
    Octopus POST "$in/scopeduserroles" @{ TeamId = $team.Id; UserRoleId = $one.Role.Id; SpaceId = $in; ProjectIds = $one.Projects; ProjectGroupIds = @(); EnvironmentIds = @(); TenantIds = @() } | Out-Null
}

if ($Live) {
    Step 'The live site'
    # Last, when Octopus has all it needs for it. A release keeps the values of the moment it was made. One from before this run
    # may have none for the live site, so it must not go on to it.
    for ($attempt = 1; @((Octopus GET "$in/tasks?project=$($project.Id)&active=true&take=1").Items).Count; $attempt++) {
        if ($attempt -ge 80) { throw 'Octopus has been busy with a release for 20 minutes. Look at it there, then run this again.' }
        if ($attempt % 4 -eq 1) { Write-Host '  waiting until Octopus has finished the release that it began...' }
        Start-Sleep -Seconds 15
    }
    Need -Renew "$in/lifecycles" 'Folium site' @{
        Description = 'Staging at once, and the live site as soon as staging has passed.'
        Phases      = @(foreach ($one in $staging, $second) {
                @{ Name = $one.Name; AutomaticDeploymentTargets = @($one.Id); OptionalDeploymentTargets = @(); MinimumEnvironmentsBeforePromotion = 0; IsOptionalPhase = $false }
            })
    } | Out-Null
    Write-Host "  each new version goes to $LiveAddress too, once staging has passed"
}

Write-Host "`nDone. Tell Claude these two lines, which are not secret:" -ForegroundColor Green
Write-Host "  OCTOPUS_URL=$url"
Write-Host "  OCTOPUS_ACCOUNT=$($known.ExternalId)"
